"""Run a paired Qwen Gamma HTTP/storage trial against archived, real provider observations."""

import argparse
import json
import math
import os
from pathlib import Path
import secrets
import statistics
import subprocess
import sys
import time

from gamma_local import API, DATABASE, ROOT, Cluster, PROCESS_FLAGS, prepare, quote
from testing.analysis.gamma_evaluation import score_run, verify_bundle

sys.path.insert(0, str(ROOT / 'apps/ai/testing'))
from local_llm_smoke import SEPARATE_SLOTS, file_digest, gpu_memory, local_engine

MODEL = '03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8'
ARCHIVE = {
    'source.json': '90c6162a938a38e0aa5560a424f016019f2d3e8f4bb21e7d4aeb68d0c079c0db',
    'inputs.json': '841a974f441e1617cbf890b11d802971045920b3d234a0f919b5daa83ee14247',
    'expected.private.json': 'd6bd6b5402b0a3950d7570e888d050818200290d79dbd553a959612d2d94683a',
}
CONTINUOUS_ARCHIVE = {
    'source.json': '865c44906a3ec649d0b6a70fe1ef56de6a787ccb58ef0f85d8fb2db7fbb1d6b9',
    'inputs.json': 'a901fb1c670568f9c65b09f58751a4dc97f2e69d8ebbc43beea621bff7dcc448',
    'expected.private.json': 'f5cfeae2b4724c5ddf8d7f7cda486f77a19438e6a3c8f1aa4b6f94dc2c0a23d8',
}


def read(path):
    return json.loads(path.read_bytes())


def owner_state(cluster, owner):
    """Fingerprint other owners' persistent financial rows and data versions across onboarding."""
    tables = cluster.sql("""SELECT table_name FROM information_schema.columns
        WHERE table_schema='payse' AND column_name='user_id'
        AND table_name NOT IN ('auth_rate_limits','demo_sessions')
        AND table_name NOT LIKE 'auth_%' ORDER BY table_name""", DATABASE)
    if not {'financial_accounts', 'financial_transactions', 'institution_links'} <= set(tables):
        raise RuntimeError('Missing financial tables')
    if any(not name.replace('_', '').isalnum() for name in tables):
        raise RuntimeError('Unexpected table name')
    selects = [f"SELECT '{name}' AS kind, to_jsonb(r)::text AS value FROM payse.{name} r "
               f"WHERE user_id <> {quote(owner)}::uuid" for name in tables]
    selects.append("SELECT 'users',id::text || ':' || data_version::text FROM payse.users "
                   f"WHERE id <> {quote(owner)}::uuid")
    return cluster.sql("SELECT md5(string_agg(kind || value, E'\\n' ORDER BY kind,value)) FROM (" +
                       ' UNION ALL '.join(selects) + ') rows', DATABASE)


def scores(summary, dataset):
    """Keep unmatched/failed cases in each denominator and never publish raw interpretations."""
    usable = [row if row.get('storedAndRetrieved') and row.get('state') == 'succeeded'
              else dict(row, interpretations=[]) for row in summary['cases']]
    score = score_run(dataset, dict(summary, cases=usable))
    overall = score['overall']
    durations = sorted(row['elapsedMillis'] for row in summary['cases']
                       if row.get('storedAndRetrieved') and row.get('state') == 'succeeded')
    return dict(basic=score['transactions']['basicAccuracy'], meaning=overall['meaningAccuracy'],
                review=overall['reviewMatch'], correctUnknown=overall['correctUnknown'],
                joint=overall['decisionMatch'], strict=overall['accuracy'], byTask={
                    k: score[k] for k in ('transactions', 'recurringCandidates')},
                reviewMatched=sum(row['reviewMatches'] for row in score['items']),
                jointMatched=sum(row['decisionMatches'] for row in score['items']),
                errorReasons=overall['errorReasons'], total=overall['items'],
                latency=dict(completed=len(durations), requested=score['manifest']['batches'],
                    withinFiveSeconds=sum(t <= 5000 for t in durations),
                    medianMs=statistics.median(durations) if durations else None,
                    p95Ms=durations[math.ceil(.95*len(durations))-1] if durations else None,
                    maxMs=max(durations, default=None)),
                unsupported=overall['unsupportedAssertion'], unnecessary=overall['unnecessaryAbstention'],
                failures=overall['failures'], byBatch=[
                    dict(name=row['name'], state=row['state'], elapsedMs=row['elapsedMillis'],
                         requestedItems=len(case['input']['items']),
                         returnedItems=len(row.get('interpretations', [])),
                         failure=row.get('error')) for case in read(dataset / 'inputs.json')
                    for row in summary['cases'] if row['name'] == case['name']],
                pipelineMs=summary['pipelineElapsedMillis'])


def reference(args, manifest):
    """Check the sealed release or the paired historical capture before starting any process."""
    if bool(args.release) != bool(args.release_sha256) or (args.release and args.baseline):
        raise ValueError('Give a pinned synthetic release or an archived comparison')
    if args.baseline is None:
        sealed = ROOT / 'apps/ai/build/local-llm-benchmark/sealed'
        name = args.dataset.name
        from local_holdout import CONFIRMATIONS, continuous_confirmation
        if args.release:
            directory = sealed.parent / name
            if args.release.parent != sealed.parent or file_digest(args.release) != args.release_sha256:
                raise ValueError('Unexpected synthetic release path or fingerprint')
            pinned = read(args.release)['sets'][name]
        elif name.startswith('continuous-') and name.removeprefix('continuous-') in CONFIRMATIONS:
            directory = sealed.parent / name
            pinned = continuous_confirmation(name.removeprefix('continuous-'))
        elif name in ('annual-a', 'annual-b', 'continuous'):
            directory = sealed / name
            pinned = read(sealed / 'release.json')['sets'][name]
        else:
            raise ValueError('Unknown pre-frozen release')
        if (args.profile != 'separate' or args.dataset != directory.resolve() or pinned != manifest
                or not manifest['independentHoldout'] or manifest['modelCalls'] != 0):
            raise ValueError('Expected a pre-frozen synthetic local release')
        if name.startswith('continuous'):
            rows = read(args.dataset / 'inputs.json')
            if len(rows) != 101 or any(len(row['input']['items']) != 10 or row['triggerKind'] != 'B'
                                       for row in rows):
                raise ValueError('Continuous benchmark must contain all 101 ten-item EX-B requests')
        return None, {}
    old = read(args.baseline / 'live-summary.json')
    old_run = read(args.baseline / 'result.json')
    continuous = manifest['sha256'] == CONTINUOUS_ARCHIVE
    expected_calls = 101 if continuous else 3
    if (manifest['sha256'] not in (ARCHIVE, CONTINUOUS_ARCHIVE)
            or manifest != read(args.baseline / 'dataset-manifest.json')
            or read(args.dataset / 'inputs.json') != read(args.baseline / 'synthetic-inputs.json')
            or (continuous and args.profile != 'separate') or (not continuous and not old['passed'])
            or not old['evaluationComplete'] or len(old['cases']) != expected_calls
            or old_run['provider'] != 'openai' or old_run['modelCalls'] != expected_calls
            or old['versions']['model'] != 'gpt-6-luna' or old['parallelism'] != 1
            or old_run['generationOutputLimit'] != 4000 or old_run['reasoningEffort'] != 'none'
            or old_run['concise'] or bool(old_run['compact']) != continuous
            or bool(old_run['statusWait']) != continuous):
        raise ValueError('Archived paired trial does not match its frozen material and settings')
    return old, dict(baseline=scores(old, args.dataset), baselineCalls=old_run['callDurations'],
                     baselineVersions=old['versions'])


def run(args):
    if args.work_dir.is_relative_to(ROOT):
        probe = (args.work_dir / 'live-summary.json').relative_to(ROOT)
        ignored = subprocess.run(['git', 'check-ignore', '--quiet', '--', str(probe)], cwd=ROOT)
        if ignored.returncode != 0:
            raise ValueError('Private trial output needs a Git-ignored or external directory')
    manifest = verify_bundle(args.dataset)
    if args.profile == 'full' and args.model_slots is not None:
        raise ValueError('Separate-sequence slots apply only to the row-scoped profile')
    slots = (args.model_slots or SEPARATE_SLOTS) if args.profile == 'separate' else 1
    old, comparison = reference(args, manifest)
    if file_digest(args.model) != MODEL:
        raise ValueError('Different model weights')
    source = read(args.dataset / 'source.json')
    owner = source['userId']
    summary = dict(modelSha256=MODEL, engineSha256=file_digest(args.server),
                   backendSha256=file_digest(args.backend_lib), frozen=manifest['sha256'],
                   timeoutSeconds=args.timeout, dataset=args.dataset.name, profile=args.profile, modelSlots=slots,
                   baselineDate=manifest['frozenAt'], **comparison, freshPaidProviderCalls=0, gpuBefore=gpu_memory())
    if old and 'timeoutSeconds' in manifest.get('profile', {}):
        summary['baselineTimeoutSeconds'] = manifest['profile']['timeoutSeconds']
    with Cluster(args.pg_bin, args.work_dir) as cluster:
        env = {key: value for key, value in os.environ.items()
               if not key.upper().startswith(('PAYSE_', 'SPRING_', 'PG', 'OPENAI_', 'LLAMA_'))}
        env.update(prepare(cluster, source, 0, evaluation=True, reservation=1_000_000,
                           qwen_trial=True))
        other_before = owner_state(cluster, owner)
        live = cluster.work / 'live-summary.json'
        with local_engine(
            args.server, args.model, args.backend_lib, 'CUDA0', True, slots=slots,
            model_alias='qwen3.5-9b-q4km-03b74727' if args.profile == 'separate' else None,
        ) as engine:
            scratch, port, bearer, ready, _, loaded = engine
            master = scratch / 'gamma-trial.key'
            master.write_bytes(secrets.token_bytes(32))
            if os.name != 'nt':
                master.chmod(0o600)
            env.update(PAYSE_GAMMA_LIVE='approved', PAYSE_GAMMA_QWEN_TRIAL='approved',
                       PAYSE_GAMMA_EVALUATION='approved', PAYSE_GAMMA_PARALLEL='1',
                       PAYSE_GAMMA_QWEN_PORT=str(port), PAYSE_GAMMA_QWEN_BEARER=bearer,
                       PAYSE_GAMMA_QWEN_TIMEOUT=str(args.timeout), PAYSE_GAMMA_KEY_FILE=str(master),
                       PAYSE_GAMMA_PROJECT='gamma-qwen-trial', PAYSE_GAMMA_PRICING='gamma-qwen-trial-v1',
                       PAYSE_GAMMA_SOURCE_VERSION=source['sourceVersion'],
                       PAYSE_GAMMA_SOURCE_FILE=str(args.dataset / 'source.json'),
                       PAYSE_GAMMA_INPUTS=str(args.dataset / 'inputs.json'),
                       PAYSE_GAMMA_REPORT=str(live), PYTHONDONTWRITEBYTECODE='1', PYTHONIOENCODING='utf-8')
            if args.profile != 'full':
                env.update(PAYSE_GAMMA_QWEN_PROFILE=args.profile, PAYSE_GAMMA_QWEN_SLOTS=str(slots),
                           PAYSE_GAMMA_WAIT='approved')
            summary.update(modelReadyMs=ready, gpuReady=loaded)
            print(f'Gamma trial ready. Local provider deadline {args.timeout}s.', flush=True)
            # Gradle prunes previous output paths using its per-project task history.
            # Give this trial its own history as well as its own compiled classes.
            command = [str(API / ('gradlew.bat' if os.name == 'nt' else 'gradlew')), '--offline',
                       '--project-cache-dir', str(cluster.work / 'gradle-project-cache'),
                       '--no-daemon', '--max-workers=1', '-Dorg.gradle.jvmargs=-Xmx384m', 'gammaLiveTest']
            with (cluster.work / 'java-tests.log').open('w', encoding='utf8') as log:
                process = subprocess.run(command, cwd=API, env=env, stdout=log, stderr=subprocess.STDOUT,
                                         timeout=max(650, 90 + 12 * manifest['batches']), creationflags=PROCESS_FLAGS)
            if process.returncode:
                raise RuntimeError('Gamma Java integration failed; inspect the private JUnit diagnostics')
        observed = read(live)
        response = observed['versions']['response']
        profile_name, _, fingerprint = response.partition('-')
        if ((old and args.profile == 'full' and observed['versions']['prompt'] != old['versions']['prompt'])
                or (args.profile != 'full' and not observed['versions']['prompt'].startswith('PAYSE-AGENT-1:'))
                or (args.profile == 'full' and response != old['versions']['response'])
                or (args.profile != 'full' and (profile_name != args.profile or len(fingerprint) != 64
                    or any(ch not in '0123456789abcdef' for ch in fingerprint)))
                or observed['versions']['model'] != 'qwen3.5-9b-q4km-03b74727'
                or not observed['evaluationComplete'] or not observed['restartRecoveryWithoutNewCalls']
                or not observed['financialSourcesPreserved'] or not observed['otherAccountsBlockedBeforeProvider']
                or observed['googleKmsCalls'] or observed['additionalRecoveryCalls']
                or not all(row.get('sameModelVisibleInput') for row in observed['cases'])
                or other_before != owner_state(cluster, owner)):
            raise RuntimeError('Pairing, recovery or ownership check failed')
        counts = cluster.sql("""SELECT count(*), count(*) FILTER (WHERE octet_length(ciphertext)>16
            AND crypto_meta->>'keyRef' LIKE 'gamma-local-v1:%'
            AND octet_length(decode(crypto_meta->>'nonce','base64'))=12
            AND octet_length(decode(crypto_meta->>'wrappedKey','base64'))=60),
            count(DISTINCT crypto_meta->>'nonce'),count(DISTINCT crypto_meta->>'wrappedKey')
            FROM payse.analysis_items""", DATABASE)
        encrypted, valid, nonces, wrapped = map(int, counts[0].split('|'))
        restored = sum(len(row.get('interpretations', [])) for row in observed['cases'])
        if not (encrypted == valid == nonces == wrapped and restored <= encrypted):
            raise RuntimeError('Unexpected ciphertext envelope or duplicate key/nonce')
        calls = [json.loads(row) for row in cluster.sql("""SELECT jsonb_build_object(
            'category', category, 'state', state, 'seconds',extract(epoch FROM finished_at-dispatched_at))
            FROM payse.analysis_cost_calls WHERE dispatched_at IS NOT NULL ORDER BY dispatched_at""", DATABASE)]
        if sum(row['category'] == 'model' for row in calls) > len(observed['cases']):
            raise RuntimeError('Unexpected extra generation')
        retention = cluster.sql("""SELECT json_build_object('active',count(*) FILTER (WHERE active),
            'reference',count(*) FILTER (WHERE is_reference),'important',count(*) FILTER (WHERE important),
            'required',count(*) FILTER (WHERE reference_policy='required')) FROM payse.analysis_items""", DATABASE)
        summary.update(qwen=scores(observed, args.dataset), qwenCalls=calls, qwenVersions=observed['versions'],
                       accountImport=observed['accountImport'], otherOwnersPreserved=True,
                       importThroughLastQueryMs=observed['importThroughLastQueryMs'],
                       restartAndRecoveryMs=observed['restartAndRecoveryMs'],
                       importThroughRecoveryMs=observed['importThroughRecoveryMs'],
                       newSessionRecoveredResults=observed['newSessionRecoveredResults'],
                       additionalRecoveryCalls=0, encryptedItems=encrypted, distinctNonces=nonces,
                       distinctWrappedKeys=wrapped, sameSourceBeforeProviderAdapter=True,
                       modelInputRepresentation='row-scoped evidence' if args.profile == 'separate' else 'full',
                       technicalPass=observed['passed'] and restored == encrypted,
                       retrievedItems=restored, retentionCounts=json.loads(retention[0]),
                       modelDispatches=sum(row['category'] == 'model' for row in calls),
                       gpuAfter=gpu_memory())
        cases = read(args.dataset / 'inputs.json')
        if cases and all(row.get('triggerKind', 'A') == 'B' and len(row['input']['items']) == 10 for row in cases):
            result = summary['qwen']
            quality = 100 * result['jointMatched'] >= 98 * result['total']
            timing = result['latency']['withinFiveSeconds'] == len(cases)
            summary['continuousAcceptance'] = dict(minimumJointPercent=98, maxEachHttpMillis=5000,
                qualityPassed=quality, latencyPassed=timing,
                passed=quality and timing and summary['technicalPass'] and summary['modelDispatches'] == len(cases))
    summary.update(clusterStopped=cluster.report['stopped'], existingConnections=cluster.report['existingClusterConnections'])
    target = API / 'build/gamma-qwen-trial' / f'{args.timeout}s-{time.time_ns()}.json'
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(summary, ensure_ascii=False, indent=2) + '\n', encoding='utf8')
    print(f"Measured {len(observed['cases'])} batches, {encrypted} encrypted items. {target.name}", flush=True)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    for name in ('dataset', 'pg-bin', 'server', 'model', 'backend-lib', 'work-dir'):
        cli.add_argument('--' + name, type=lambda value: Path(value).resolve(), required=True)
    cli.add_argument('--baseline', type=lambda value: Path(value).resolve())
    cli.add_argument('--release', type=lambda value: Path(value).resolve(),
                     help='Pre-registered synthetic bundle manifest under the local benchmark directory')
    cli.add_argument('--release-sha256', help='SHA-256 recorded when the independent release was frozen')
    cli.add_argument('--profile', choices=('full', 'separate'), default='full')
    cli.add_argument('--model-slots', choices=(5, 10), type=int, help='Local decoder slots for one EX-B request')
    cli.add_argument('--timeout', type=int, choices=(20, 120), required=True)
    run(cli.parse_args())
