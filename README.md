# 게임 로그 수집 파이프라인 — AWS 인프라 아키텍처 설계 및 IaC

> 과제 ①: AWS 아키텍처 구성도 설계 + Terraform 코드 제출 

로컬 Docker Compose로 구현한 파이프라인(`FastAPI → Redis Streams → Consumer → MongoDB`)을 AWS 프로덕션 환경으로 확장한 설계입니다. 수집 API → 버퍼 → 비동기 소비 → 저장이라는 구조는 그대로 유지하고, 각 구성요소를 AWS 서비스로 매핑했습니다.

---

## 0. 설계 대전제: 비용 효율

클라우드 설계에서 "좋은 서비스"를 나열하는 것과 "필요한 서비스"를 고르는 것은 다릅니다. 본 설계는 아래 기준으로 서비스를 선택했습니다.

- **워크로드에 없는 요구사항을 위해 비용을 지불하지 않는다.** 게임 로그는 write-heavy / read-rare 워크로드이며, 현재 요구사항은 "적재"까지다. 순서 보장·재생·실시간 조회처럼 지금 필요 없는 기능은 확장 방향으로만 남긴다.
- **상시 기동 리소스를 최소화한다.** 서버리스(SQS, S3)로 대체 가능한 구간에 상시 인스턴스(Kinesis 샤드, DB 클러스터)를 두지 않는다.
- **관리 컴포넌트 수 자체를 줄인다.** 구성요소가 하나 줄면 비용뿐 아니라 장애 지점과 운영 부담이 함께 준다.

이 기준에 따라 버퍼는 **SQS**, 저장소는 **S3**, 컴퓨팅은 **ECS Fargate**를 선택했습니다. 각 판단 근거는 아래 3~5장에 정리합니다.

---

## 1. 아키텍처 구성도

<!-- 구성도 이미지 삽입 -->
![AWS Architecture](diagrams/aws-architecture.png)

### 요청 흐름

```
① Client → Internet Gateway → ALB (Public Subnet, Multi-AZ)
② ALB → ECS Fargate API 태스크 (Private Subnet, AZ 분산) — 200 OK 즉시 응답
③ API → SQS SendMessage                                  — 로그 버퍼링
④ ECS Fargate Consumer → SQS 폴링 (Long Polling)          — 배치 수신
⑤ Consumer → S3 업로드 (gzip NDJSON, 파티셔닝 키) → 성공 시 SQS Delete
   └ 처리 5회 실패 메시지는 DLQ로 자동 격리
```

---

## 2. 로컬 구현 ↔ AWS 매핑

| 역할 | 로컬 (Docker Compose) | AWS | 비고 |
|---|---|---|---|
| 수집 API | FastAPI 컨테이너 | **ECS Fargate** + ALB | 기존 이미지 그대로 배포 |
| 로그 버퍼 | Redis Streams (Consumer Group, XACK) | **SQS** (+ DLQ) | Receive→처리→Delete가 XREADGROUP→처리→XACK와 1:1 대응 |
| 소비 워커 | Consumer 컨테이너 (배치 insert) | **ECS Fargate** Consumer | 배치 로직 유지, 목적지만 교체 |
| 재처리 보장 | Redis pending 재처리 | SQS **Visibility Timeout** | 미처리 메시지 자동 재노출 |
| 로그 저장소 | MongoDB | **S3** (파티셔닝 + 수명주기) | 4장 참고 |
| 내부 네트워크 | `log-net` bridge | **VPC** Private Subnet + SG | 외부 노출은 ALB뿐 |
| 헬스체크 | compose healthcheck | **ALB Health Check** (`/healthz`) | 로컬 엔드포인트 재사용 |

---

## 3. 컴퓨팅 선택: 왜 ECS(Fargate)인가

과제 스펙상 "가상 서버(또는 컨테이너 서비스)"이므로 EC2도 요건은 충족하지만, 이미 컨테이너화된 워크로드라는 전제에서 EC2와 ECS를 비교했습니다.

| 기준 | EC2 (직접 운영) | **ECS on Fargate (채택)** |
|---|---|---|
| 배포 단위 | VM + 수동/스크립트 배포 | 컨테이너 이미지 그대로 |
| 직접 관리 범위 | OS 패치, Docker 설치, ASG, 배포 스크립트 | 태스크 정의만 |
| 고정 비용 | 인스턴스 상시 과금 | 태스크 실행 시간만 과금 |
| 운영 인력 부담 | 낮음 | 낮음 |
| 현 워크로드 적합성 | 컨테이너 기반 파이프라인과 불일치 | 적합 |

- **EC2 제외 근거**: 과제 ①에서 이미 모든 컴포넌트를 컨테이너화했습니다. 이를 VM에 다시 수동 배포하면 컨테이너화의 이점(이미지 단위 배포·롤백, 환경 일관성)을 스스로 버리는 셈이고, AMI 관리·OS 패치·배포 스크립트라는 운영 비용이 새로 생깁니다. 컨테이너 워크로드에 어울리지 않는 선택입니다.
- **ECS 내에서 Fargate를 선택한 이유** (vs ECS on EC2): EC2 launch type은 호스트 인스턴스 풀의 사이징·패치·빈패킹을 직접 관리해야 하지만, Fargate는 태스크 스펙만 정의하면 됩니다. 태스크 수 = 비용이라 트래픽 변동이 큰 로그 워크로드의 종량제 원칙에도 부합합니다. 상시 고부하로 예약 할인(Savings Plan) 최적화가 유리해지는 시점에 ECS on EC2 전환을 검토합니다.

---

## 4. 저장소 선택: 왜 DocumentDB가 아닌 S3인가

로컬 구현(MongoDB)과의 호환성만 보면 DocumentDB(MongoDB 호환 관리형)가 가장 자연스럽지만, **현재 요구사항은 로그의 "적재"** 입니다. 조회 기능이 요구사항에 없는 상태에서 상시 기동 DB 클러스터를 두는 것은 대전제(비용 효율)에 어긋납니다.

| 기준 | DocumentDB | **S3 (채택)** |
|---|---|---|
| 과금 구조 | 인스턴스 상시 과금 (최소 HA 구성도 월 $100대) + 스토리지 | 저장량 종량제 (GB당 ~$0.025) + 요청 |
| 쓰기 확장성 | 인스턴스 스케일업 필요 | 사실상 무제한, 병목 없음 |
| 운영 부담 | 사이징·패치·백업·비밀번호 관리 | 없음 (서버리스) |
| 조회 | 인덱스 기반 즉시 쿼리 | Athena 스캔 쿼리 (초 단위, 스캔량 과금) |
| 네트워크 | Data Subnet + SG + 전용 라우팅 필요 | **Gateway VPC Endpoint (무료)** → NAT 비용도 절감 |
| 부수 효과 | — | VPC에서 Data Subnet 계층 자체가 삭제되어 구조 단순화 |

- **채택 근거**: write-heavy / read-rare 로그 워크로드에서 저장 단가·쓰기 확장성·운영 부담 모두 S3가 우위입니다. 수명주기 정책(90일 후 Glacier IR 이전, 1년 후 삭제)으로 보존 비용을 자동 최적화하고, 키를 `dt=YYYY-MM-DD/hour=HH/`로 파티셔닝해 추후 Athena 분석에 그대로 대비합니다.
- **감수한 트레이드오프와 대응**:
  - *실시간 개별 조회 불가* — "특정 유저 최근 로그 즉시 조회" 같은 운영성 쿼리가 요구사항에 추가되면, 그 시점에 조회 전용 계층(DynamoDB 또는 DocumentDB)을 추가합니다. 필요가 확인되기 전에 미리 비용을 지불하지 않습니다.
  - *Small file 문제* — 로그 1건당 객체 1개로 업로드하면 PUT 요청 비용과 Athena 성능이 모두 무너집니다. Consumer가 건수/시간 기준(예: 1,000건 또는 60초)으로 버퍼링해 gzip NDJSON으로 묶어 업로드합니다. 로컬 구현의 배치 `insert_many` 로직과 구조가 동일하며, 목적지만 바뀝니다.

---

## 5. 버퍼 선택: 왜 Kinesis가 아닌 SQS인가

| 기준 | **SQS (채택)** | Kinesis Data Streams |
|---|---|---|
| 처리 모델 | 개별 메시지, 처리 후 삭제 | 스트림, 보존 기간 내 재생 |
| 소비 확인 | Receive → 처리 → Delete | 체크포인트 직접 관리 (별도 DynamoDB 필요) |
| 순서 보장 | 없음 | 샤드 내 보장 |
| 다중 소비자 | 불가 | 가능 (fan-out) |
| 실패 격리 | **DLQ 내장** | 직접 구현 |
| 과금 | 요청 수 종량제 | 처리량 기반 |

- 현 구조는 producer 1종 → consumer 1종이고, 로그에 타임스탬프가 있어 저장 순서 보장이 불필요합니다. Kinesis의 강점(순서·재생·다중 소비)을 쓸 일이 없는 상태에서 채택하면 체크포인트 저장소(DynamoDB)와 관리 포인트만 늘어납니다.
- SQS의 Receive → 처리 → Delete는 로컬 Redis Streams의 XREADGROUP → 처리 → XACK와 의미상 1:1 대응이며, Visibility Timeout이 pending 재처리를, 내장 DLQ가 poison message 격리를 추가 구현 없이 해결합니다.
- 같은 로그를 복수 소비자가 읽어야 하는 요구(예: 적재 + 실시간 분석 동시)가 생기면 SNS fan-out 또는 Kinesis 전환을 검토합니다.

---

## 6. 네트워크 설계 (VPC / Subnet / AZ)

| 계층 | CIDR (AZ-a / AZ-c) | 배치 리소스 | 외부 경로 |
|---|---|---|---|
| Public | 10.0.0.0/24 / 10.0.1.0/24 | ALB, NAT Gateway | IGW |
| Private (App) | 10.0.10.0/24 / 10.0.11.0/24 | ECS API·Consumer 태스크 | NAT (아웃바운드만), S3는 Gateway Endpoint 직결 |

- **가용 영역 2개(ap-northeast-2a / 2c)** 에 모든 계층을 동일 배치. ALB가 두 AZ의 API 태스크로 트래픽을 분산하며, 단일 AZ 장애 시에도 서비스가 유지됩니다.
- **외부 노출 최소화**: 인터넷에서 직접 접근 가능한 것은 ALB(80/443)뿐. 태스크는 모두 Private Subnet에 격리합니다 (로컬 구현에서 8000 포트만 노출한 원칙과 동일).
- **SQS·S3는 VPC 밖 리전 서비스**라 DB용 Data Subnet 계층이 필요 없고, SG 인바운드 규칙이 필요한 구간은 ALB → API(:8000) 하나뿐입니다.
- **비용 최적화 지점**: S3 Gateway VPC Endpoint는 무료이며, 로그 업로드 트래픽(전송량의 대부분)이 NAT의 GB당 처리 비용을 우회합니다. NAT는 프로덕션 기준 AZ별 1개, 개발 환경은 `single_nat_gateway = true`로 1개만 생성합니다.
- **IAM 최소 권한**: API 태스크는 `sqs:SendMessage`만, Consumer 태스크는 SQS 수신·삭제와 대상 버킷 `s3:PutObject`만 허용합니다.

### 컨테이너 이미지: ECR 권장 (Docker Hub 사용 가능하나 비권장)

이미지 URI는 변수라 Docker Hub(`docker.io/<repo>:<tag>`)도 동작합니다. 다만 Private Subnet의 모든 태스크가 NAT Gateway의 단일 IP로 pull하므로, Docker Hub의 IP당 rate limit에 걸리면 오토스케일링·장애 복구 시 태스크 기동 자체가 실패할 수 있습니다. 배포 안정성을 위해 ECR 사용을 권장합니다.

---

## 7. Terraform 코드 구성

```
terraform/
├── versions.tf                # Terraform ≥1.6, AWS Provider ~>5.0, 원격 백엔드(주석)
├── variables.tf               # 입력 변수 (CIDR, 이미지 URI, 태스크 사양, 보존 기간 등)
├── vpc.tf                     # ★ VPC, 2계층 Subnet ×2AZ, IGW, NAT, Route Table
├── security.tf                # Security Group (SG 참조 기반 최소 권한)
├── alb.tf                     # ALB, Target Group(ip, /healthz), HTTP Listener
├── ecs.tf                     # ★ ECS 클러스터, IAM, API/Consumer 태스크·서비스, Auto Scaling
├── sqs.tf                     # 로그 버퍼 SQS + DLQ (redrive 5회)
├── s3.tf                      # 로그 버킷 (암호화·수명주기·Gateway Endpoint)
├── outputs.tf                 # ALB DNS, 큐 URL, 버킷명 등
└── terraform.tfvars.example   # 변수 예시 (민감정보 제외)
```

★ 과제에서 요구한 핵심 인프라(VPC/Subnet 구성, API 서버용 ECS 인프라)에 해당합니다.

### 사용 방법 (참고 — 실제 실행 검증은 과제 범위 외)

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # 이미지 URI 등 수정
terraform init
terraform plan        # 생성될 리소스 검토
# terraform apply     # 실제 프로비저닝 시에만 실행
```

- 모든 `.tf` 파일은 HCL 파서 기준 문법 검증을 완료했습니다. (`terraform validate`는 provider 다운로드가 필요해 미실행 — 과제 조건상 실행 검증 불요)
- 하드코딩 없이 변수화 + `count` 기반 AZ 반복 구조로, AZ 추가 시 변수만 수정하면 됩니다.

---

## 8. 향후 확장 방향

필요가 확인되는 시점에 추가할 항목입니다 (미리 붙이지 않음 — 대전제 참고).

1. **분석 계층**: S3 파티셔닝 구조를 그대로 활용해 Glue Catalog + Athena 연결
2. **조회 요구 발생 시**: 조회 전용 계층(DynamoDB/DocumentDB)을 Consumer의 이중 쓰기로 추가
3. **다중 소비자 요구 발생 시**: SNS fan-out 또는 Kinesis 전환
4. **HTTPS**: ACM 인증서 발급 후 443 리스너 추가, 80은 리다이렉트 전환
5. **CI/CD**: GitHub Actions → ECR push → ECS 롤링 배포
