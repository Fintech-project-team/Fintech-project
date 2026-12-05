"""2026-11-04: 감마 성능 구성의 설치·연결 점검·상태. 학습·생성·전체 평가는 실행하지 않는다."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
from urllib.error import HTTPError, URLError
from urllib.request import HTTPSHandler, HTTPRedirectHandler, ProxyHandler, Request, build_opener

import javaproperties
import release_server as release
import server_runtime as runtime


PREFIX = 'payse.gamma-local.'
OPENAI_MODEL = 'gpt-6-luna'
QWEN_MODEL = 'qwen3.5-9b-q4km-03b74727'
LOCAL_POLICY_VERSION = 'qwen-local-v1'
FIELDS = ('enabled', 'llm-file', 'key-file', 'state-directory', 'source-version')


class NoRedirect(HTTPRedirectHandler):
    """2026-11-04: 자격 헤더가 다른 주소로 따라가지 않게 한다. 사용: probe."""
    def redirect_request(self, request, fp, code, message, headers, new_url):
        return None


def selected(properties):
    """2026-11-04: 명시 프로필만 감마 로컬 기능으로 취급한다. 사용: 설치/시작/상태."""
    return 'gamma-local' in [part.strip() for part in properties.get('spring.profiles.active', '').split(',')]


def regular(path, outside=True):
    """2026-11-04: Git 밖의 일반 파일만 자격 경로로 허용한다."""
    path = runtime.outside_git(Path(path)) if outside else Path(path)
    if not path.is_absolute():
        raise ValueError("AI file path must be absolute")
    if not path.is_file() or path.is_symlink() or path.stat().st_size > 16384:
        raise ValueError('AI private file unavailable')
    return path


def credential(values):
    """2026-11-04: 명시적으로 선택한 자격만 메모리에서 읽는다. 반환값을 출력하지 않는다."""
    if values.get('provider') == 'qwen':
        path = Path(values['localBearerFile'])
        if not path.is_absolute():
            raise ValueError('Local Qwen requires an absolute bearer file')
        key_file = regular(path)
        if key_file.stat().st_size > 128:
            raise ValueError('Invalid local Qwen credential')
        key = key_file.read_text(encoding='ascii').strip()
        if not re.fullmatch(r'[a-f0-9]{64}', key):
            raise ValueError('Invalid local Qwen credential')
        return key
    key = values.get('apiKey', '')
    if values.get('apiKeyEnvFile'):
        if key:
            raise ValueError('Choose one AI credential source')
        entries = re.findall(r'^\s*(?:export\s+)?OPENAI_API_KEY\s*=\s*(.*?)\s*$',
                             regular(values['apiKeyEnvFile'], outside=False).read_text(encoding='utf-8'), re.M)
        if len(entries) != 1:
            raise ValueError('AI credential unavailable')
        key = entries[0].strip('"\'')
    if not re.fullmatch(r'[A-Za-z0-9_.-]{8,512}', key):
        raise ValueError('AI credential unavailable')
    return key


def validate(properties):
    """2026-11-04: 키 생성·API 호출·DB 변경 없이 명시된 로컬 구성을 확인한다."""
    if not selected(properties):
        return {'enabled': False}
    if any(not properties.get(PREFIX + field) for field in FIELDS):
        raise ValueError('Gamma AI configuration incomplete')
    if properties[PREFIX + 'enabled'] != 'true' or properties.get('PAYSE_ANALYSIS_SETTINGS_FILE'):
        raise ValueError('Gamma and Google KMS configurations cannot be combined')
    source = properties[PREFIX + 'source-version']
    key = regular(properties[PREFIX + 'key-file'])
    if key.stat().st_size != 32:
        raise ValueError('Existing local master key must have 32 bytes; it will not be replaced')
    state = runtime.outside_git(properties[PREFIX + 'state-directory'])
    if not state.is_dir():
        raise ValueError('Prepare the private AI state directory first')
    llm = read_model(properties[PREFIX + 'llm-file'])
    validate_identifiers(source, llm['provider'], properties.get(PREFIX + 'project', ''),
                         properties.get(PREFIX + 'pricing', ''))
    return {'enabled': True, 'state': state, 'llm': llm}


def validate_identifiers(source, provider, project, pricing):
    """Check source scope and external cost identifiers before creating any private setup files."""
    if not re.fullmatch(r'fixture:gamma-(?:(?:year|challenge):1:[0-9-]+:[0-9]+|fresh:(?:development|holdout):[0-9]+)', source):
        raise ValueError('An explicit synthetic gamma source version is required')
    if provider == 'openai' and not all(re.fullmatch(r'[A-Za-z0-9_.-]{1,120}', value)
                                        for value in (project, pricing)):
        raise ValueError('Invalid AI cost policy identifier')


def read_model(path, expected_provider=None):
    """Validate just the selected provider and its private credentials before writing setup files."""
    llm = release.properties(regular(path))
    if expected_provider is not None and llm.get('provider') != expected_provider:
        raise ValueError('The settings do not match the selected provider')
    common = {'enabled', 'provider', 'model', 'reasoningEffort'}
    if llm.get('enabled') != 'true' or llm.get('reasoningEffort') != 'none':
        raise ValueError('AI settings differ from the validated gamma profile')
    if llm.get('provider') == 'qwen':
        if (set(llm) != common | {'localPort', 'localBearerFile'} or llm['model'] != QWEN_MODEL
                or not re.fullmatch(r'[1-9][0-9]{0,4}', llm['localPort']) or int(llm['localPort']) > 65535):
            raise ValueError('Invalid local Qwen settings')
    elif (llm.get('provider') != 'openai' or llm.get('model') != OPENAI_MODEL
            or set(llm) - {'apiKeyEnvFile'} != common | {'apiKey'}):
        raise ValueError('AI settings differ from the validated gamma profile')
    credential(llm)
    return llm


def connection_fingerprint(llm, key):
    """Bind access checks to the selected model, credential and (for Qwen) local endpoint."""
    identity = llm['model'] + '\n' + key
    if llm['provider'] == 'qwen':
        identity += '\nqwen\n' + llm['localPort']
    return hashlib.sha256(identity.encode()).hexdigest()


def probe_model(llm, key, opener):
    """Inspect model metadata and local readiness without generating or following redirects."""
    def document(url):
        request = Request(url, headers={'Authorization': 'Bearer ' + key})
        with opener.open(request, timeout=8) as response:
            raw = response.read(32769)
            if response.status != 200 or len(raw) > 32768:
                return {}
            value = json.loads(raw)
            return value if isinstance(value, dict) else {}

    if llm['provider'] == 'qwen':
        base = 'http://127.0.0.1:' + llm['localPort']
        models = document(base + '/v1/models').get('data')
        return (isinstance(models, list) and len(models) == 1 and isinstance(models[0], dict)
                and models[0].get('id') == QWEN_MODEL and document(base + '/health').get('status') == 'ok')
    return document('https://api.openai.com/v1/models/' + llm['model']).get('id') == OPENAI_MODEL


def probe(properties, force=False, opener=None):
    """2026-11-04: 자격/모델 변경 때 한 번 모델 접근을 점검한다. 생성 가능/정확도 검증과 구분한다."""
    config = validate(properties)
    if not config['enabled']:
        return {'status': 'DISABLED'}
    llm = config['llm']
    key = credential(llm)
    fingerprint = connection_fingerprint(llm, key)
    target = config['state'] / 'ai-connection.json'
    with runtime.lock(config['state']):
        previous = read(target)
        if (llm['provider'] != 'qwen' and not force and previous.get('credentialFingerprint') == fingerprint
                and previous.get('status') == 'MODEL_ACCESSIBLE' and previous.get('checkedAt')):
            return dict(previous, reused=True)
        opener = opener or build_opener(ProxyHandler({}), NoRedirect(), HTTPSHandler())
        status = 'UNAVAILABLE'
        try:
            if probe_model(llm, key, opener):
                status = 'MODEL_ACCESSIBLE'
        except HTTPError as error:
            status = 'AUTHORIZATION_FAILED' if error.code in (401, 403) else 'UNAVAILABLE'
        except (OSError, URLError, ValueError):
            pass
        result = {'status': status, 'checkedAt': datetime.now(timezone.utc).isoformat(),
                  'credentialFingerprint': fingerprint, 'generationPerformed': False,
                  'responsesPermissionVerified': False}
        runtime.write_json(target, result)
        return dict(result, reused=False)


def read(path):
    """2026-11-04: 누락·손상된 상태를 완료로 읽지 않는다."""
    try:
        if path.is_symlink() or path.stat().st_size > 16384:
            return {}
        value = json.loads(path.read_text(encoding='utf-8'))
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def status(properties, process_id=None):
    """2026-11-04: 현재 서버 준비와 과거 접근/실제 분석 관측을 구별한다. 자격과 경로는 반환하지 않는다."""
    if not selected(properties):
        return {'enabled': False, 'preparation': 'DISABLED'}
    try:
        config = validate(properties)
    except (OSError, ValueError):
        return {'enabled': True, 'preparation': 'INVALID_CONFIGURATION', 'runtimeReady': False}
    saved = read(config['state'] / 'ai-status.json')
    installed = read(config['state'] / 'ai-profile.json')
    connection = read(config['state'] / 'ai-connection.json')
    llm = config['llm']
    key = credential(llm)
    material = llm['model'] + '\n' + llm['reasoningEffort'] + '\ndefault\n' + key
    matching_profile = installed.get('model') == llm['model']
    if llm['provider'] == 'qwen':
        response = installed.get('responseVersion')
        if not isinstance(response, str):
            response = ''
        matching_profile = matching_profile and bool(re.fullmatch(r'separate-[a-f0-9]{64}', response))
        material += '\nqwen\n' + llm['localPort'] + '\n' + response
    llm_fingerprint = hashlib.sha256(material.encode()).hexdigest()
    key_fingerprint = 'gamma-local-v1:' + hashlib.sha256(regular(properties[PREFIX + 'key-file']).read_bytes()).hexdigest()
    policy = LOCAL_POLICY_VERSION
    if llm['provider'] == 'openai':
        policy = properties[PREFIX + 'project'] + ':' + properties[PREFIX + 'pricing']
    configuration = llm_fingerprint + key_fingerprint + policy + properties[PREFIX + 'source-version']
    expected = hashlib.sha256((json.dumps(installed, separators=(',', ':'), ensure_ascii=False) + configuration).encode()).hexdigest()
    intact = bool(matching_profile and installed == saved.get('profile') and saved.get('preparedAt')
                  and saved.get('fingerprint') == expected)
    fingerprint = connection_fingerprint(llm, key)
    current = connection.get('credentialFingerprint') == fingerprint
    return {'enabled': True, 'preparation': saved.get('preparation', 'PENDING') if intact else 'PENDING',
            'runtimeReady': bool(intact and process_id and process_id == saved.get('processId')),
            'preparationReused': saved.get('preparationReused', False) if intact else False,
            'preparedAt': saved.get('preparedAt') if intact else None,
            'preparationCount': saved.get('preparationCount', 0),
            'agent': saved.get('agent', 'NOT_PREPARED') if intact else 'NOT_PREPARED',
            'modelAccess': connection.get('status', 'NOT_CHECKED') if current else 'NOT_CHECKED',
            'modelAccessCheckedAt': connection.get('checkedAt') if current else None,
            'providerSuccessAt': saved.get('providerSuccessAt') if intact else None,
            'analysisValidatedAt': saved.get('analysisValidatedAt') if intact else None,
            'providerFailureAt': saved.get('providerFailureAt') if intact else None,
            'analysisFailureAt': saved.get('analysisFailureAt') if intact else None,
            'lastEvent': saved.get('lastEvent') if intact else None, 'profile': installed if intact else None}


def configure(directory, properties):
    """2026-11-04: 명시 동의를 받은 새 설치에만 별도 키/프로필 설정을 만들며 기존 키를 교체하지 않는다."""
    provider = input('감마 모델 공급자 [qwen] / openai: ').strip().lower() or 'qwen'
    values = {'enabled': 'true', 'key-file': str(directory / 'gamma-master.key'),
              'state-directory': str(directory / 'ai-state')}
    files = {}
    if provider == 'qwen':
        llm_file = regular(input('설치된 Qwen llm.properties의 절대 경로: ').strip())
        read_model(llm_file, expected_provider='qwen')
        values['llm-file'] = str(llm_file)
    elif provider == 'openai':
        env_file = regular(input('사용할 API 키 파일의 절대 경로 (.env): ').strip(), outside=False)
        llm = {'enabled': 'true', 'provider': 'openai', 'model': OPENAI_MODEL,
               'reasoningEffort': 'none', 'apiKey': '', 'apiKeyEnvFile': str(env_file)}
        credential(llm)
        values['llm-file'] = str(directory / 'llm.properties')
        values['project'] = input('DB에 준비된 분석 비용 프로젝트 ID: ').strip()
        values['pricing'] = input('DB에 준비된 가격 정책 버전: ').strip()
        files['llm.properties'] = javaproperties.dumps(llm, timestamp=False).encode()
    else:
        raise ValueError('Unknown gamma model provider')
    values['source-version'] = input('현재 감마 합성 데이터 sourceVersion: ').strip()
    validate_identifiers(values['source-version'], provider, values.get('project', ''), values.get('pricing', ''))
    files['gamma-master.key'] = os.urandom(32)
    if any((directory / name).exists() for name in files):
        raise FileExistsError('Existing AI configuration or master key must be preserved')
    runtime.private_directory(directory / 'ai-state')
    for name, content in files.items():
        descriptor = os.open(directory / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, 'wb') as stream:
            stream.write(content)
    properties['spring.profiles.active'] += ',analysis,gamma-local'
    properties.update({PREFIX + key: value for key, value in values.items()})
    validate(properties)


def main():
    """2026-11-04: 기존 비공개 서버 properties를 사용해 AI 연결 또는 상태를 확인한다."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'status'))
    parser.add_argument('--properties', required=True)
    arguments = parser.parse_args()
    properties = release.properties(regular(arguments.properties))
    if arguments.action == 'check':
        result = probe(properties, force=True)
        result.pop('credentialFingerprint', None)
    else:
        result = status(properties)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    try:
        main()
    except Exception:
        raise SystemExit('AI setup failed; check the private configuration. No generation was performed.')
