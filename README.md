# 게임 로그 수집 파이프라인 — AWS 인프라 아키텍처 설계 및 IaC

게임 로그 수집 파이프라인을 AWS 프로덕션 환경에 맞게 설계했습니다. **클라우드 환경의 특성에 맞춰 아키텍처를 설계**하여 비용과 운영 부담을 최소화하는 것을 목표로 했습니다.

---

## 0. 설계 원칙

두 가지 원칙으로 컴포넌트를 선택했습니다. 각 선택의 구체적인 근거는 2장에서 다룹니다.

- **원칙 1 — 비용 효율성**: 상시 실행되는 서버·클러스터를 최소화하고, 쓴 만큼만 과금되는 서버리스/관리형 컴포넌트로 대체합니다. 게임 로그는 **한 번 쓰고 거의 조회하지 않는(write-once, read-rarely)** 데이터라, 이를 위해 저장소를 24시간 켜 두는 것은 낭비이기 때문입니다.
- **원칙 2 — 운영 효율성**: 장애·패치·모니터링 대상이 되는 컴포넌트 수 자체를 줄입니다. 버퍼링·배치·적재를 관리형 서비스에 맡겨 직접 운영할 표면을 최소화합니다.

> 이 원칙에 따라 초기 1차안(Kinesis Data Streams + ECS Consumer + DocumentDB)을 **Firehose + S3 + Glacier**로 단순화했습니다.

---

## 1. 아키텍처 구성도

<img width="623" height="843" alt="Image" src="https://github.com/user-attachments/assets/09001616-1ae3-444e-80f8-561f9bb09d17" />

### 요청 흐름

```
1. Client → Internet Gateway → ALB 
2.  ALB → ECS Fargate API 태스크 
3.  API → Firehose PutRecord   
4.  Firehose → S3 적재 
5.  S3 → 90일 경과 → Glacier 자동 아카이빙 (Lifecycle 정책)
```

API는 Firehose에 레코드를 넣은 뒤 곧바로 `200 OK`를 반환하므로, 클라이언트는 적재 완료를 기다리지 않습니다.


---

## 2. 기술 선택 근거

### 2-1. 왜 ECS Fargate 인가

| 항목 | **ECS Fargate (선택)** | EC2 (자체 관리) |
|---|---|---|
| 서버/노드 관리 | 불필요 | AMI·패치·용량 직접 관리 |
| 과금 | 태스크 실행 시간만큼 | 인스턴스 상시 과금 |
| 상시 API에 적합 | 적합 | 적합하나 관리 부담 |
| 확장 | 태스크 수 Auto Scaling | ASG 구성 필요 |

- **관리 부담 최소화**: EC2처럼 OS 패치·AMI 관리·노드 스케일링을 신경 쓸 필요가 없습니다. 컨테이너만 올리면 됩니다.
- **기존 자산 재사용**: 기존 FastAPI 컨테이너 이미지를 ECR에 올려 배포합니다.

### 2-2. 왜 Firehose 인가 (Kinesis Data Streams / SQS 비교)

로그를 **S3에 안정적·저비용으로 적재**하는 것이 목적입니다. 실시간 처리(수백 ms 이내 반응)는 필요하지 않습니다.

| 항목 | **Data Firehose (선택)** | Kinesis Data Streams | SQS |
|---|---|---|---|
| 주 용도 | 스트림을 S3/Redshift 등에 **자동 적재** | 실시간 스트림 처리 | 메시지 큐 (작업 분산·디커플링) |
| 소비자(Consumer) 코드 | **불필요**  | 직접 구현 | 직접 구현 |
| S3 적재 | **기본 내장** (버퍼링·압축·파티셔닝) | 별도 Consumer/Firehose 필요 | 별도 Consumer 필요 |
| 샤드/용량 관리 | **불필요** (자동) | 샤드 관리 또는 On-Demand | 불필요 |
| 체크포인트 관리 | **불필요** | 필요 | 불필요 |
| 지연 시간 | 버퍼링으로 최소 ~60초 | 실시간 | 실시간 |
| 비용 모델 | **수집 데이터량(GB)당** | 샤드 시간 + PUT 요청 | 요청 수당 |
| 운영 부담 | **매우 낮음** | 높음 | 중간 |

**결론**: 목적이 S3 아카이빙이고 실시간성이 불필요하므로 **Firehose가 최적**입니다.

- *Kinesis Data Streams* 는 이상 탐지·실시간 대시보드처럼 **즉시 처리**가 필요할 때 적합합니다. 지금은 그 요구가 없고, 도입 시 Consumer·체크포인트라는 관리 컴포넌트가 다시 늘어납니다.
- *SQS* 는 워커 간 **작업 분산**이 목적일 때 적합합니다. S3로의 스트리밍 적재는 SQS의 목적이 아니며, 결국 배치·적재 Consumer를 직접 만들어야 합니다.

### 2-3. 왜 S3 인가 (DocumentDB가 아니라)

게임 로그의 데이터 특성은 **추가 전용(append-only), write-once·read-rarely** 입니다. 

| 항목 | **Amazon S3 (선택)** | Amazon DocumentDB |
|---|---|---|
| 데이터 특성 적합도 | 추가 전용 로그에 최적 | 잦은 조회·수정 워크로드에 최적 |
| 상시 실행 컴포넌트 | **없음 (서버리스)** | 클러스터 인스턴스 ×N 상시 실행 |
| 비용 모델 | **저장한 용량 + 요청 수만큼** | **인스턴스 시간 24×7 상시 과금** |
| 확장성 | 사실상 무제한 자동 | 인스턴스 사이징·스토리지 관리 필요 |
| 내구성 | 99.999999999%(11 9s) | 복제본 기반 |
| 분석 | **Athena/Glue로 직접 쿼리** | 자체 쿼리 엔진 |
| 아카이빙 | **Lifecycle → Glacier 자동** | 별도 백업/export 필요 |
| 운영 부담 | 매우 낮음 | 중간~높음 |

**결론**: 거의 수정되지 않는 로그를 위해 DB 클러스터를 상시 켜 두는 것은 비용·운영 양쪽에서 비효율적입니다. 트래픽이 없으면 컴퓨팅 비용이 들지 않는 S3가 이 워크로드에 맞습니다.

- **분석이 필요해지면?** S3에 쌓인 로그를 **Athena로 직접 SQL 쿼리**합니다. 상시 실행 DB 없이 필요할 때만 분석 비용이 발생합니다.
- **Glacier 계층화**: 최근 로그는 S3 Standard(즉시 조회), 90일 지난 로그는 Glacier(저비용 장기 보관)로 Lifecycle 정책이 자동 이동시킵니다. 

---

## 3. 네트워크 설계 (VPC / Subnet / AZ)

| 계층 | CIDR (AZ-2a / AZ-2c) | 배치 리소스 | 외부 경로 |
|---|---|---|---|
| Public | 10.0.0.0/24 / 10.0.1.0/24 | ALB, NAT Gateway | IGW |
| Private | 10.0.10.0/24 / 10.0.11.0/24 | ECS Fargate API 태스크 | NAT Gateway (아웃바운드만) |

- **가용 영역 2개(ap-northeast-2a / 2c)** 에 걸쳐 배치. ALB가 두 AZ의 API 태스크로 부하를 분산하고, 단일 AZ 장애 시에도 서비스가 유지됩니다.
- **외부 노출 최소화**: 인터넷에서 직접 닿는 것은 ALB(80/443)뿐이고, API 태스크는 Private Subnet에 격리됩니다.
- **VPC Endpoint(비용 최적화)**: Private Subnet의 API 태스크가 Firehose로, Firehose가 S3로 보내는 트래픽은 **VPC Endpoint**를 통하면 NAT 데이터 처리 비용을 아끼고 트래픽이 AWS 내부망에 머뭅니다. 
- S3·Glacier는 리전 관리형 서비스로 VPC 외부에 위치하며, Firehose가 관리형 전송 경로로 적재합니다.

---

## 4. Terraform 코드 구성

아키텍처 다이어그램과 1:1로 대응하는 **4개 모듈**로 구성했습니다.

```
terraform/
├── main.tf                     # 모듈 조립 (network → alb / log_delivery → ecs_api)
├── variables.tf                # 루트 입력 변수
├── outputs.tf                  # API 엔드포인트, 버킷명 등 주요 출력
├── versions.tf                 # Terraform ≥1.6, AWS Provider ~>5.0
├── terraform.tfvars.example    # 변수 예시
└── modules/
    ├── network/                # ★ VPC, Public/Private Subnet ×2AZ, IGW, NAT, S3 Endpoint
    ├── alb/                    # ALB, Target Group(/healthz), HTTP Listener, ALB SG
    ├── ecs_api/                # ★ ECS 클러스터, Fargate API 태스크·서비스, IAM, Auto Scaling
    └── log_delivery/           # Firehose Delivery Stream, S3 버킷, Glacier Lifecycle
```


### 모듈 간 의존 관계

```
network ──┬──────────────► alb ──────► ecs_api
          └──────────────────────────►   ▲
                       log_delivery ─────┘  (Firehose 스트림 이름/ARN 주입)
```

- `ecs_api`는 `alb`의 SG ID·Target Group ARN, `log_delivery`의 Firehose 스트림을 입력으로 받습니다. 모듈 간 참조는 전부 output → variable로만 이루어져 각 모듈이 독립적으로 재사용 가능합니다.
- IAM 최소 권한: API 태스크 역할은 지정된 Firehose 스트림에 대한 `firehose:PutRecord*`만 허용합니다.
- `log_delivery`에는 다이어그램의 `+90 days` 흐름이 S3 Lifecycle 규칙(`transition → GLACIER`)으로 구현되어 있고, Firehose는 GZIP 압축 + 날짜 파티셔닝(`logs/year=/month=/day=`)으로 적재해 추후 Athena 분석에 대비했습니다.
- `network`에는 다이어그램의 `S3 endpoint`가 Gateway 타입 VPC Endpoint(무료)로 구현되어 Private Subnet → S3 트래픽이 NAT를 우회합니다.

### 사용 방법

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # 이미지 URI 등 수정
terraform init
terraform plan        # 생성될 리소스 검토
# terraform apply     # 실제 프로비저닝 시에만 실행
```

- 상태 파일 원격 백엔드(S3 + DynamoDB Lock)는 `versions.tf`에 주석으로 명시했습니다.

---

## 5. 추후 개선 방향

현재 설계는 **저비용 로그 아카이빙**에 최적화되어 있습니다. 요구사항이 확장되면 아래 방향으로 발전시킬 수 있습니다.

### 5-1. 로그 "분석" 요구사항이 나오면 → DocumentDB 도입

지금 구조에서 분석은 S3에 쌓인 로그를 **Athena로 가끔 조회**하는 수준입니다. 하지만 아래처럼 **분석이 상시 요구사항**이 되면 이야기가 달라집니다.

- 특정 유저·세션·아이템 기준으로 **자주, 낮은 지연**으로 조회해야 할 때
- 인덱스 기반 조회, 집계, 대시보드 실시간 갱신이 필요할 때

이때는 로그 분석 계층으로 **DocumentDB를 도입**합니다. Firehose가 S3에 적재하는 아카이빙 경로는 그대로 두고, 분석 대상 로그를 DocumentDB에도 적재(또는 S3 → DocumentDB 로딩)하여 **원본은 S3(저비용 보관), 분석은 DocumentDB(인덱스·쿼리)** 로 역할을 분리하는 구조입니다.


### 5-2. "실시간성" 요구사항이 나오면 → Kinesis Data Streams 도입

현재 Firehose는 버퍼링(최소 ~60초)을 거쳐 S3에 적재하므로 **준실시간(near-real-time)** 입니다. 아래처럼 즉시 처리가 필요해지면 실시간 스트림 계층을 추가합니다.

- 어뷰징·핵·이상 행동 **실시간 탐지 및 알림**
- 라이브 운영 대시보드(동시접속·이벤트 지표) **실시간 갱신**

이때는 API와 Firehose 사이에 **Kinesis Data Streams**를 두고 트래픽을 팬아웃합니다.

```
API → Kinesis Data Streams ┬→ 실시간 소비자(EC2/ECS)  → 탐지·알림·대시보드
                           └→ Firehose               → S3(기존 아카이빙 경로 유지)
```

이렇게 하면 **기존 S3 아카이빙은 그대로 두면서** 실시간 처리 경로만 얹을 수 있습니다. 
