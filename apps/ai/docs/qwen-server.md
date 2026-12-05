# Qwen 분석 서버 운영

PAYSE API는 `database,auth,finance,analysis` 프로필에서 로컬 Qwen을 선택할 수 있다. 이 선택은 분석을 요청한 모든 인증 계정에 적용된다. 계정 소유권, 원천 검증, 사용자 확인, 작업 상태, 결과 암호화와 조회는 계속 API가 담당한다. Android 앱의 주소와 분석 응답 형식은 동일하다.

## Windows 원터치 제어

운영자는 바탕 화면에서 Qwen을 시작하고 상태를 확인하거나 종료할 수 있다. PAYSE API와 Qwen은 별도로 켜고 끈다. 아래 설치 명령은 GPU PC에서 한 번 실행한다. 경로는 그 PC의 엔진·모델 파일에 맞춘다. 설치에 Python 3.11 이상이 필요하다.

```powershell
.\apps\ai\tools\Install-QwenControls.ps1 -Server "D:/llama/llama-server.exe" -Model "D:/models/Qwen3.5-9B-Q4_K_M.gguf" -BackendLib "D:/llama/cuda_v13/ggml-cuda.dll"
```

| 바탕 화면 바로가기 | 동작                                                                                                                                                   |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| PAYSE AI 시작      | 모델 파일 지문을 확인하고 엔진을 시작한다. 인증과 모델 준비가 끝나면 상태 창을 연다. 이미 실행 중이면 같은 엔진을 표시한다.                            |
| PAYSE AI 상태      | 3초마다 준비 상태, 진행·대기 요청 수, PID, 가동 시간, 엔진 메모리, 시스템 여유 메모리, GPU 사용률·메모리를 표시한다. 창을 닫아도 엔진은 계속 실행된다. |
| PAYSE AI 종료      | 이 설치가 시작한 엔진을 정상 종료한다. 집계에서 진행·대기 요청이 확인되면 완료를 기다린 뒤 다시 누른다.                                                |

상태 창의 **실행 중**은 이 설치가 포트를 소유하고, 인증된 엔진의 모델 ID와 준비 응답을 모두 확인했다는 뜻이다. 앱의 전체 분석 작업은 PAYSE API에서 확인한다. 요청 수는 현재 추론 엔진의 집계이며, 확인할 수 없는 값은 ‘확인 불가’로 표시한다. GPU 수치는 장치 전체 기준이다. 다른 프로세스가 포트를 쓰면 원래 시작한 도구를 확인한다. 감독하는 프로세스의 식별 정보가 달라졌다면 상태 창에 불일치를 표시하고 종료 요청을 보류한다.

기본 설치 폴더는 현재 사용자의 `%LOCALAPPDATA%\PAYSE-Qwen`이다. 설치를 다시 실행해 제어 도구를 갱신할 수 있다. 기존 인증 키·API 설정은 보존된다. 엔진·모델·포트를 바꾸려면 먼저 종료한 뒤 새 옵션으로 설치한다. 키와 모델·설치 상태는 Git 밖에서 관리한다. 터미널에서도 같은 설치를 제어할 수 있다.

```powershell
$qwen = Join-Path $env:LOCALAPPDATA 'PAYSE-Qwen/qwen.cmd'
& $qwen start
& $qwen status --json
& $qwen monitor
& $qwen stop
```

## 포그라운드 실행

Python 3.11 이상, llama.cpp의 `llama-server` 실행 파일, Qwen3.5 9B Q4_K_M GGUF, 서비스 계정과 운영자만 읽을 수 있는 Git 밖의 폴더를 준비한다. 모델 SHA-256은 `03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8`이다. 실행기가 기동할 때 파일 전체의 지문을 검사한다. Windows의 분리형 CUDA 설치본은 같은 설치에 포함된 `ggml-cuda.dll`도 지정한다.

아래 명령은 저장소 루트에서 실행한다. 예시 경로는 설치된 파일과 이미 준비한 비공개 폴더에 맞춘다. 키는 최초 한 번 생성한다.

```powershell
$runner = "apps/ai/tools/qwen_server.py"
$keyFile = "D:/PAYSE-private/qwen.bearer"
python -B $runner init-key --key-file $keyFile
python -B $runner serve --server "D:/llama/llama-server.exe" --backend-lib "D:/llama/cuda_v13/ggml-cuda.dll" --model "D:/models/Qwen3.5-9B-Q4_K_M.gguf" --key-file $keyFile
```

`준비 완료`가 나오면 다른 터미널에서 아래 명령으로 같은 모델과 키를 확인한다. 기본 포트는 `18081`이다. 포트를 바꿀 때는 두 명령 모두에 `--port`를 지정하고 API 설정도 맞춘다. 상태 조회는 모델 목록과 준비 상태만 읽으며 거래 분석을 만들지 않는다.

```powershell
python -B apps/ai/tools/qwen_server.py status --key-file "D:/PAYSE-private/qwen.bearer"
```

종료하려면 진행 중인 분석이 끝난 뒤 **`serve`를 실행한 창에서 Ctrl+C**를 누른다. 이 명령은 자신이 시작한 추론 프로세스만 종료한다. 대기 중이거나 이후 제출된 분석은 엔진 연결에 실패할 수 있으며 앱의 기존 실패·명시적 재시도 흐름을 따른다.

## PAYSE API 전환

1. 이 공급자를 포함한 서버 JAR와 일반 분석 프로필을 사용한다. 기존 OpenAI 설정을 보관하고 [Qwen 설정 예시](../config/qwen.properties.example)를 비공개 `llm.properties`로 복사한다. `enabled=true`, `localPort=18081`, `localBearerFile`에는 API 서비스가 읽을 수 있는 키 파일의 절대 경로를 지정한다. Windows properties 파일에는 경로 구분자로 `/`를 쓴다.
2. 비공개 `analysis.properties`의 `llmSettingsFile`로 그 파일을 가리킨다. 운영 DB의 승인 비용 정책에 같은 모델 ID, 새 `pricingVersion`, `inputMicrosPerMillion=0`, `cachedMicrosPerMillion=0`, `outputMicrosPerMillion=0`, `countingMicros=0`을 등록한다. 시험에 사용한 요청 한도는 입력 12,000·출력 4,000토큰이다. 기존 사용액과 예약을 보존한다. 일반 계정은 기존 Google KMS 키·권한·토큰 공급과 양수 `kmsMicros`가 필요하다. [API 설정과 비용 장부](../../api/docs/analysis-runtime.md)
3. 엔진의 `status`가 성공하면 준비한 설정으로 PAYSE API를 재기동한다. 처음에는 합성 계정으로 신규 작업 접수, 결과 저장과 재조회를 확인한다. 모델 ID·공개 규칙 버전·비용 정책 버전이 캐시를 구분한다. 운영에서 기존 공급자로 되돌릴 때는 보관한 설정과 해당 비용 정책을 함께 복구한 뒤 API를 재기동한다.

현재 테스트폰 서버가 `gamma-local` 프로필이라면 그 키는 감마 한 계정 전용이다. 위의 전체 계정 전환에는 일반 분석 프로필과 운영 키 보호 설정이 필요하다.

## API와 GPU가 다른 PC에 있을 때

GPU PC에서 위와 같이 엔진을 실행한다. API PC에서는 두 장비 간 인증된 SSH 접속을 준비하고, 해당 서비스 계정만 접근할 수 있는 키 파일을 양쪽에 배치한다. 다음 터널을 API 서비스와 함께 유지한다. 엔진과 API 양쪽 모두 루프백으로 접근한다.

```powershell
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:18081:127.0.0.1:18081 operator@gpu-host
```

API PC에서 같은 `status` 명령으로 터널과 모델 ID를 확인한다. 엔진은 로컬 주소에만 바인딩하고, API는 시스템 프록시와 리디렉션을 거치지 않는다. 연결 오류나 다른 모델이 응답하면 기존 작업 실패로 반환한다. 다른 공급자 재호출은 발생하지 않는다.

## 실제 판독 경로

이 구성은 거래마다 근거를 묶고 공개 적요 규칙으로 가능한 판정을 제안한다. Qwen이 후보·유보·근거 보존 방식을 선택하면 Java가 해당 거래, 허용 코드와 원천을 다시 대조한다. 한 묶음의 독립 프롬프트를 한 번에 생성하며 모델 기본 설정은 10슬롯, 슬롯당 4,096토큰, 온도 0, 시드 42다. 모델을 올리는 시간과 준비 후 분석 지연은 따로 측정한다. [판독기와 성능 평가](README.md)

## 2026-12-04 전환 전 검증

RTX 4070 Ti 12GB에서 배포 JAR에 포함된 판독기를 운영 기동 도구로 두 번 실행했다. 동결한 개발 거래·반복 후보 40건 중 기본 분류·의미·확인 상태가 함께 맞은 항목은 두 번 모두 39건이었다. 최종 빌드에서 모델 준비 후 10건씩 처리하고 Java 검증을 끝내는 데 각각 2.729초, 2.362초, 2.206초, 3.191초가 걸렸다. 정상 인증, 잘못된 키 거절, 추론 프로세스 종료 후 상태 조회도 확인했다. 개발 자료에서 측정한 수치다.

별도 감마 PostgreSQL·HTTP 시험에서 동결 사례 22건을 가져와 같은 판독기로 분석했다. 기본 분류는 해당 거래 17/17건, 의미와 사용자 확인 경로는 각각 22/22건, 판단 유보는 5/5건 일치했다. 22건 모두 암호화 저장·재조회됐고 재시작 후 결과 조회의 추가 모델 호출은 0회였다. 15건, 5건, 2건 요청의 접수부터 결과 조회까지는 각각 6.561초, 63.748초, 61.916초였다. API는 10건 미만 요청에 기존 수집 대기 60초를 적용한다. 감마 시험 키로 검증한 결과이며 일반 계정 배포 때는 운영 KMS를 점검한다.
