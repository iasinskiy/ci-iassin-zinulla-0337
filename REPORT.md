# CSS4005 Final Project Report · Bike sharing

## 1. Executive Summary & Project Metadata

| Field | Value |
| --- | --- |
| Student | Iassin Zinulla |
| Student ID / variant | `0337` |
| Course | CSS4005 Cloud Infrastructure Construction, Narxoz University |
| Track | AWS, personal account |
| Report date | 17 December 2026 |
| Resource prefix and `Project` tag | `ci-iassin-zinulla-0337` |
| Region and availability zones | Frankfurt, `eu-central-1` · `eu-central-1a` and `eu-central-1b` |
| Repository | [iasinskiy/ci-iassin-zinulla-0337](https://github.com/iasinskiy/ci-iassin-zinulla-0337) |
| Demo | [Demo Walkthrough Video (Google Drive / YouTube)](https://youtu.be/swxGqMGazSY?si=j0k2g1mtsf9CDdUx) |
| Actual spend / monthly budget | **$9.12 / $15.00 USD** |
| Final deployment state | Torn down after the OBS Studio walkthrough. Local Terraform state is empty and the EC2 console capture shows terminated instances. |

Bike sharing is a FastAPI service that lists bikes and records trips. It ran on private ARM64 k3s workers across two availability zones behind an internet-facing HTTPS Application Load Balancer (ALB). Self-hosted PostgreSQL handled transactions, ClickHouse recorded analytics events, and S3 held attachments and logical backups. GitHub Actions shipped immutable releases through ECR and Systems Manager using short-lived AWS credentials.

The lab restored its PostgreSQL backup in **2 seconds** and promoted its streaming replica and verified database access in **121 seconds**. The steady-load exercise targeted **350 requests/s**, with HPA scaling from **2 to 5** replicas. During the worker-loss drill, sampled readiness probes stayed at **HTTP 200**, the Auto Scaling Group (ASG) replaced the terminated worker, and the unhealthy-target alarm returned to **OK**. Actual spend came in **$5.88 below budget**.

### Variant applied

| Variant setting | Value | Implementation or evidence |
| --- | --- | --- |
| Theme and owner | `Bike sharing`, Iassin Zinulla (`0337`) | [Deployment template](deploy/k8s/app.yaml.tftpl) and [root variables](terraform/variables.tf) |
| Resource prefix and VPC CIDR | `ci-iassin-zinulla-0337`, `10.29.0.0/16` | [Terraform inputs](terraform/terraform.tfvars) |
| Traffic pattern and CPU target | `steady`, HPA at `50%` CPU, 2–5 replicas | [Load script](scripts/drills/steady_load.py) and [HPA](deploy/k8s/app.yaml.tftpl) |
| Recovery objectives and retention | RPO 4 h, RTO 1 h, retention 14 days | [Database runbook](scripts/drills/README.md) and [snapshot policy](terraform/modules/database/snapshots.tf) |
| Monthly AWS budget | `$15.00` USD | [Budget capture](docs/screenshots/evidence23_m6_budget_quality.png) |
| Database and analytics | PostgreSQL primary plus streaming replica, separate ClickHouse required | [Database module](terraform/modules/database/main.tf) |
| Cluster | `k3s-on-autoscaled-vms`, one server and an agent ASG with minimum two | [Compute module](terraform/modules/compute/main.tf) |
| Password policy | Minimum 12 characters, symbol optional | [App checker](app/security.py), [PostgreSQL hook](scripts/postgres/passwordcheck.c), [tests](tests/test_app.py) |
| Alarms | CPU > 80%, 5xx > 20/min, four total | [Alarm definitions](terraform/modules/observability/main.tf) |

## 2. System Architecture

```mermaid
flowchart TB
  Users["Internet clients"]
  Actions["GitHub Actions"]
  STS["AWS STS / GitHub OIDC"]
  SSM["AWS Systems Manager"]
  ECR["Amazon ECR"]
  CW["CloudWatch metrics, alarms and Logs Insights"]
  S3["S3 attachments and logical backups"]
  SM["AWS Secrets Manager"]
  DLM["Data Lifecycle Manager / EBS snapshots"]
  ACM["ACM imported self-signed certificate"]

  subgraph VPC["Frankfurt VPC · 10.29.0.0/16"]
    IGW["Internet gateway"]
    ALB["Internet-facing ALB · HTTPS 443 · HTTP 80 redirect"]
    subgraph A["eu-central-1a"]
      subgraph PA["Public · 10.29.1.0/24"]
        ENIA["ALB subnet attachment"]
        NAT["Shared NAT gateway + Elastic IP"]
      end
      subgraph AA["Private app · 10.29.11.0/24"]
        Server["k3s server · t4g.small"]
        WorkerA["ASG agent · t4g.micro"]
      end
      subgraph DA["Private DB · 10.29.21.0/24"]
        Primary["PostgreSQL primary · 10.29.21.10"]
        CH["ClickHouse · 10.29.21.11"]
      end
    end
    subgraph B["eu-central-1b"]
      subgraph PB["Public · 10.29.2.0/24"]
        ENIB["ALB subnet attachment"]
      end
      subgraph AB["Private app · 10.29.12.0/24"]
        WorkerB["ASG agent · t4g.micro"]
      end
      subgraph DB["Private DB · 10.29.22.0/24"]
        Replica["PostgreSQL streaming replica · 10.29.22.10"]
      end
    end
    HPA["HPA · 2–5 replicas at 50% CPU"]
    Pods["Bike sharing pods · HTTP 8000"]
    NodePort["NodePort Service · TCP 30080"]
    Traefik["Traefik Ingress · / → Service"]
  end

  Users -->|HTTPS| IGW --> ALB
  ACM -->|TLS certificate| ALB
  ALB --- ENIA
  ALB --- ENIB
  ALB -->|HTTP 30080 / readyz| NodePort
  Traefik --> NodePort
  NodePort --- WorkerA
  NodePort --- WorkerB
  NodePort --> Pods
  Server --> WorkerA
  Server --> WorkerB
  HPA --> Pods
  Pods -->|TCP 5432 TLS · initial writer| Primary
  Primary -->|Async WAL stream| Replica
  Pods -.->|TCP 5432 · writer after promotion| Replica
  Pods -->|TCP 8123| CH
  AA -.-> NAT
  AB -.-> NAT
  DA -.-> NAT
  DB -.-> NAT
  NAT --> IGW
  Actions -->|OIDC| STS
  Actions -->|SHA-tagged image| ECR
  Actions -->|Run Command| SSM
  SSM -.->|Deploy / administer| Server
  SSM -.->|Private administration| Primary
  ECR -->|Image pulls| WorkerA
  ECR -->|Image pulls| WorkerB
  SM -->|Boot credentials| Server
  SM -->|Boot credentials| Primary
  SM -->|Boot credentials| Replica
  SM -->|Boot credentials| CH
  Pods -->|Attachments| S3
  Primary -->|Logical backup while writable| S3
  Replica -.->|Logical backup after promotion| S3
  DLM -.->|Snapshots both PostgreSQL data disks| Primary
  DLM -.-> Replica
  Pods -->|Node log shipper| CW
  ALB -->|Metrics| CW
```

The ALB forwards to the workers' local NodePort endpoints. The manifests also define a Traefik Ingress that routes the root prefix to the same Service. The ASG spans both app subnets. The single k3s server, shared NAT gateway, and ClickHouse instance are in `eu-central-1a`. The worker drill removed capacity in `eu-central-1b` while those dependencies remained available. [Network](terraform/modules/network/main.tf) · [ALB](terraform/modules/compute/alb.tf) · [Kubernetes manifests](deploy/k8s/app.yaml.tftpl)

### Shared responsibility

AWS operates the physical infrastructure, hypervisor and managed service platforms used for load balancing, object storage, secrets, monitoring and remote access. The project owner manages guest OS and package patching, Kubernetes configuration, IAM policy and credentials, data protection and drills. Running PostgreSQL and ClickHouse on EC2 puts database installation, access controls, replica maintenance, backup validation and failover on the project owner. [Database operations runbook](scripts/drills/README.md)

### Architecture decision records

| Decision | Context and alternatives considered | Consequences |
| --- | --- | --- |
| ADR 1 · Three tiers in two AZs with one NAT | The variant requires six subnets and a $15 budget. A NAT per AZ would remove a shared egress dependency. The lab uses a single NAT in `eu-central-1a`. | Workers and PostgreSQL peers span AZs. Private egress depends on AZ A and may incur cross-AZ charges from AZ B. [Network module](terraform/modules/network/main.tf) |
| ADR 2 · ARM64 k3s on EC2 | The variant calls for self-managed Kubernetes. A multi-server k3s control plane would improve control-plane availability at a higher baseline cost. The lab uses one server and two baseline agents. | HPA handles pod demand and the ASG replaces lost workers. Control-plane recovery remains an operator responsibility. [Compute module](terraform/modules/compute/main.tf) |
| ADR 3 · Self-hosted data services | The variant requires PostgreSQL and ClickHouse on EC2. A single PostgreSQL node with backup-only recovery would be simpler. A managed relational service was considered for the course comparison and is outside the deployment requirements. | Streaming replication allows promotion of an existing copy. S3 backups and EBS snapshots provide independent recovery paths. The operator must fence, promote, redirect the app and reseed the former writer. [Database module](terraform/modules/database/main.tf) · [Drill runbook](scripts/drills/README.md) |
| ADR 4 · SHA releases with OIDC and SSM | The release process needs a reproducible image and access to a private cluster. Mutable tags or long-lived deployment keys would weaken rollback traceability and add credential maintenance. | Scanned images retain full commit labels in immutable ECR. OIDC provides temporary credentials and SSM can deploy to the private server. The OIDC role's repository scope and privileged Run Command access make workflow review important. [Workflow](.github/workflows/ci-cd.yml) · [OIDC role](terraform/github_oidc.tf) |

## 3. Infrastructure as Code (Terraform Modules)

Terraform requires version `>= 1.11.0, < 2.0.0`. The root pins the AWS provider major version, commits the provider lock file, sets the default `Project` tag and wires the six modules together. With the default null `app_image_tag`, Terraform provisions the base and ECR first. Supplying a published tag enables compute and its dashboard and alarms. A fresh deployment defaults to `pg_primary`. The recorded M4 deployment selected the promoted `pg_replica`. The root uses local state and Terraform's local locking. The provider lock file records dependency selections, and the repository defines no remote state backend. State, plans, local overrides and exported secret material belong outside Git. The state can contain the ACM private key even though Secrets Manager values use Terraform write-only fields. [Root configuration](terraform/main.tf) · [Variables](terraform/variables.tf) · [Providers](terraform/versions.tf) · [M4 bootstrap](docs/M4.md) · [Git exclusions](.gitignore)

| Module | Resources and responsibility |
| --- | --- |
| [`network`](terraform/modules/network) | VPC, six subnets, IGW, three route tables, public NAT and Elastic IP, stateless DB subnet ACL |
| [`storage_secrets`](terraform/modules/storage_secrets) | S3 bucket with SSE-S3 (`AES256`), versioning and Block Public Access. Current objects and noncurrent versions use 14-day rules, with a separate expired-delete-marker rule. Platform and database credentials are generated and written to Secrets Manager. |
| [`security_iam`](terraform/modules/security_iam) | Four tier security groups, app and database EC2 instance profiles, scoped data access, ECR pull and CloudWatch log permissions, SSM managed-instance access |
| [`database`](terraform/modules/database) | PostgreSQL 16 primary and asynchronous standby, independent ClickHouse LTS installation, encrypted gp3 volumes and DLM policy |
| [`compute`](terraform/modules/compute) | Ubuntu 24.04 ARM64 launch templates, k3s `v1.34.10+k3s1`, private control plane, multi-AZ agent ASG, ALB, listeners, target group and imported ACM certificate |
| [`observability`](terraform/modules/observability) | CloudWatch dashboard, four metric alarms, application log group and saved request trace query |
| [Root](terraform) | Immutable application ECR repository with scan-on-push and a 14-day cleanup policy for untagged images. GitHub OIDC provider and deployment role. |

### Historical resource inventory

Identifiers below come from the pre-teardown Terraform output snapshot. They identify historical resources and contain no credential values. The M2 subnet console capture shows a different set of AWS-assigned IDs with the same subnet plan.

| Tier | AZ | CIDR | Historical subnet ID | IPv4 default route |
| --- | --- | --- | --- | --- |
| Public | `eu-central-1a` | `10.29.1.0/24` | `subnet-045772ad1d0761eda` | Internet gateway |
| Public | `eu-central-1b` | `10.29.2.0/24` | `subnet-0daa85085c4758264` | Internet gateway |
| App | `eu-central-1a` | `10.29.11.0/24` | `subnet-0d6212230d7bdab6a` | Shared NAT gateway |
| App | `eu-central-1b` | `10.29.12.0/24` | `subnet-03cd7cc41407e9eff` | Shared NAT gateway |
| Db | `eu-central-1a` | `10.29.21.0/24` | `subnet-0a98a8cbb95802220` | Shared NAT gateway |
| Db | `eu-central-1b` | `10.29.22.0/24` | `subnet-047dafff4b796ec35` | Shared NAT gateway |

| Resource | Historical identifier or endpoint |
| --- | --- |
| VPC | `vpc-0cedaadc942aa729c` |
| NAT gateway | `nat-0b00824616ac66a69` |
| DB network ACL | `acl-0f8bf217689da26ff` |
| Route table · app | `rtb-0724a9d6c5ba55796` |
| Route table · db | `rtb-08fad8ef416eca1c4` |
| Route table · public | `rtb-0e677c1b1aec2f223` |
| Security group · alb | `sg-00bbe612d0c0a7578` |
| Security group · app | `sg-05f013a97c07cc613` |
| Security group · clickhouse | `sg-04a08646e8bde921b` |
| Security group · postgresql | `sg-06aae95d8ea4cf61d` |
| EC2 instance profiles | `ci-iassin-zinulla-0337-app`, `ci-iassin-zinulla-0337-db` |
| ALB HTTPS endpoint | `https://ci-iassin-zinulla-0337-alb-740288019.eu-central-1.elb.amazonaws.com` |
| ALB target group | `arn:aws:elasticloadbalancing:eu-central-1:341587306247:targetgroup/ci-iassin-zinulla-0337-app/20a65cf3efb2ba2c` |
| App NodePort | `30080` |
| k3s server | `i-02dec6e83927a48f8` · `10.29.11.10` · `t4g.small` |
| k3s agents ASG | `ci-iassin-zinulla-0337-k3s-agents` |
| `pg_primary` | `i-0e2964f2754492a7a` · `10.29.21.10:5432` · `t4g.small` |
| `pg_replica` | `i-0a760e5d4fd6a1b4e` · `10.29.22.10:5432` · `t4g.micro` |
| `clickhouse` | `i-0ee6b91b20d28afcb` · `10.29.21.11:8123` · `t4g.small` |
| PostgreSQL primary and replica EBS data volumes | `vol-06b296bea12add657`, `vol-0ae85789b8fce94a5` |
| PostgreSQL snapshot lifecycle policy | `policy-06fade6fa1e152c38` |
| S3 storage bucket | `ci-iassin-zinulla-0337-storage` |
| Platform secret ARN | `arn:aws:secretsmanager:eu-central-1:341587306247:secret:ci-iassin-zinulla-0337/platform-secrets-xnnxMe` |
| Database secret ARN | `arn:aws:secretsmanager:eu-central-1:341587306247:secret:ci-iassin-zinulla-0337/database-secrets-qpJavh` |
| ECR repository | `341587306247.dkr.ecr.eu-central-1.amazonaws.com/ci-iassin-zinulla-0337-app` |
| GitHub Actions IAM role | `arn:aws:iam::341587306247:role/ci-iassin-zinulla-0337-github-actions-role` |
| CloudWatch dashboard | `ci-iassin-zinulla-0337-dashboard` |
| Application log group | `/aws/k3s/ci-iassin-zinulla-0337/app` |
| Saved Logs Insights query | `ci-iassin-zinulla-0337/Request trace` |

### Base infrastructure and storage evidence

**M2 · Six subnets across Frankfurt AZs A and B.**

![VPC console showing the six project subnets and their CIDRs](<docs/screenshots/Снимок экрана 2026-12-11 001745.png>)

**M2 · Versioning, Block Public Access and lifecycle rules.** The application reads and writes attachments under `items/` through the private bucket API and streams downloads via FastAPI. The application currently uses SDK `GetObject` and `PutObject`, so the evidence covers application-mediated storage. A presigned URL expiry test is absent. [Storage adapter](app/storage.py) · [Attachment routes](app/main.py) · [Bucket configuration](terraform/modules/storage_secrets/main.tf)

![S3 bucket overview and enabled versioning](docs/screenshots/evidence03_s3_bucket_settings.png)

![S3 Block Public Access enabled](docs/screenshots/evidence03b_s3_public_access.png)

![S3 lifecycle rules for versions and delete markers](docs/screenshots/evidence03c_s3_lifecycle.png)

## 4. Application & Kubernetes Deployment

| Endpoint | Behavior |
| --- | --- |
| `GET /` | HTML landing page with the app name, owner, version and serving hostname |
| `GET /info` | JSON deployment identity and runtime settings, including version, Git SHA, hostname, database engine, storage backend and analytics status |
| `GET /healthz` | Process liveness, returning `{"status":"ok"}` |
| `GET /readyz` | Checks PostgreSQL and storage. Returns HTTP 200 when both checks pass and 503 otherwise. The ALB and Kubernetes both use this endpoint. |
| `GET /metrics` | Prometheus exposition for request counts and duration, item count and DB reachability |
| `GET /api/bikes`, `GET /api/trips` | Paginated bike inventory and trip history |
| `POST /api/trips/start`, `POST /api/trips/{trip_id}/end` | Transactionally claim and release bikes. After commit, the app records `trip_start` and `trip_end` in ClickHouse. |
| `POST /api/admin/check-password` | Evaluates minimum length, character classes and common passwords. A symbol is optional. |

The FastAPI middleware propagates a supplied `X-Request-ID` or generates one, returns it in the response header and logs `request_id`, method, path, status and duration in JSON. Application configuration resolves `CLICKHOUSE_URL` through `CLICKHOUSE_URL_FILE`. PostgreSQL uses the `app_rw` role and `sslmode=require`. [Application routes and middleware](app/main.py) · [Configuration](app/config.py) · [Logging](app/logs.py)

The `bike-sharing` namespace contains a Deployment, NodePort Service, Traefik Ingress, HPA and NetworkPolicy. The Deployment starts with two replicas and restricts scheduling to labeled agents. A soft topology spread constraint uses `kubernetes.io/hostname` with maximum skew 1 and `ScheduleAnyway`. With one worker in each AZ this can distribute replicas across zones. Placement is best effort and HPA scale-down can leave both pods on the same worker. Each application container requests 100 millicores and 128 MiB and is limited to 500 millicores and 256 MiB. Startup and liveness probe `/healthz`. Readiness probes `/readyz`. The HPA uses average CPU utilization relative to requests. The EC2 ASG has minimum and desired capacity 2 and maximum 4, checks EC2 health and replaces failed instances. The repository defines no demand-driven ASG scaling policy. [Deployment and HPA](deploy/k8s/app.yaml.tftpl) · [ASG](terraform/modules/compute/main.tf)

**M4 · Published image and healthy ALB targets.** The bootstrap tag in ECR was `1897e06d6af49989a726a1185feddd5638860b25`. The two worker targets were healthy on port 30080.

![ECR image identity and two healthy ALB targets](docs/screenshots/evidence08_m4_aws_ecr_alb.png)

**M4 · Cluster and secret-file permissions.** Two pods were Ready across the two private workers. The mounted application files were owned by UID 10001 and had mode `0400`.

![k3s nodes, Ready pods, HPA, NetworkPolicy and secret-file modes](docs/screenshots/evidence09_m4_k3s_cluster_secrets.png)

**M4 · HTTPS smoke and trip round trip.** HTTP redirected with 301. The service reported PostgreSQL and S3 ready, and trip 4 was started at Central and ended at South. The successful start and end returned 201 and 200 and produced matching ClickHouse events.

![ALB redirect, application readiness and trip 4 via HTTPS](docs/screenshots/evidence10_m4_https_api_trip.png)

![Structured trip request logs and ClickHouse trip start and end events](docs/screenshots/evidence11_m4_clickhouse_logs.png)

## 5. CI/CD Pipeline & DevSecOps

1. **Quality and security.** Pull requests and pushes to `main` run a read-only quality job. Gitleaks scans fetched Git history with redaction. Python 3.12 runs Ruff lint and format checks and pytest. Terraform formatting and validation run with the committed provider lock. Trivy runs an IaC configuration scan with `trivy config` and reports high and critical findings with exit code 0.
2. **Build and scan.** Releases use GitHub OIDC to assume an AWS role through STS. Buildx and QEMU build a `linux/arm64` image with the full lowercase 40-character Git SHA as its ECR tag. A retry or manual redeployment can pull an existing tag. Trivy reports fixable high and critical vulnerabilities and blocks on fixable critical vulnerabilities. Only scanned new images are pushed. The Dockerfile uses a multi-stage build and a non-root runtime.
3. **Deploy and smoke test.** On `main` pushes and manual dispatches, the release job invokes [`scripts/rollback.sh`](scripts/rollback.sh) for the selected SHA. It checks ECR, uses SSM Run Command on the k3s server, updates the app and init-container images and sets `APP_VERSION` and `GIT_SHA` in the same patch. It waits for the rollout and checks `/healthz`, `/readyz` and both version fields from `/info` via the ALB.
4. **Rollback.** A manual dispatch with an earlier SHA in `deploy_tag` reuses the same image gate, rollout and smoke checks. The captured manual run completed successfully in **2m 23s**. The Actions summary shows the dispatch and green jobs. The target SHA and before/after responses are outside the captured summary.

[CI/CD workflow](.github/workflows/ci-cd.yml) · [Dockerfile](Dockerfile) · [Release runbook](docs/M5.md)

![GitHub Actions repository secret names only](docs/screenshots/evidence12_m5_github_oidc_secrets.png)

![Successful three-job push pipeline, completed in four minutes and thirteen seconds](docs/screenshots/evidence13_m5_cicd_pipeline_green.png)

![Gitleaks history scan reporting no leaks in the captured run](docs/screenshots/evidence14_m5_security_scans.png)

![Successful manually dispatched rollback workflow](docs/screenshots/evidence15_m5_rollback_drill.png)

## 6. Security Posture

### Network and host boundaries

Only the ALB security group admits public ingress, on TCP 80 and 443. EC2 hosts have no public IPv4 addresses. Host bootstrap disables SSH, and there is no port 22 ingress rule, EC2 key pair or bastion. Administrators use Systems Manager Session Manager and CI uses Systems Manager Run Command. IMDSv2 is required and EC2 root disks and PostgreSQL data volumes are encrypted.

| Source | Destination | Port / protocol | Purpose |
| --- | --- | --- | --- |
| Internet IPv4 | ALB security group | TCP 80, 443 | HTTP redirect and HTTPS entry point |
| ALB security group | App security group | TCP 30080 | NodePort traffic and `/readyz` checks |
| App security group | PostgreSQL security group | TCP 5432 | Application transactions |
| App security group | ClickHouse security group | TCP 8123 | Internal analytics HTTP |
| PostgreSQL security group | PostgreSQL security group | TCP 5432 | Streaming replication between the PostgreSQL peers |
| App security group | App security group | TCP 6443, TCP 10250, UDP 8472 | k3s API, kubelet and Flannel VXLAN |

Both database subnets additionally use a stateless ACL that allows configured data ports and return traffic, denies other VPC TCP flows and permits external HTTPS egress plus ephemeral replies. The pod policy restricts app ingress to ALB subnet CIDRs and Traefik and limits egress to cluster DNS, the configured DB addresses, instance metadata and regional S3 ranges. Reachability controls are traceable to source, with direct negative probes from the internet and public tier absent from the retained captures. The ALB terminates TLS with a Terraform-generated self-signed certificate imported into ACM and forwards over HTTP inside the VPC. The lab smoke checks skip certificate trust validation. [Security groups](terraform/modules/security_iam/security_groups.tf) · [DB ACL](terraform/modules/network/db_acl.tf) · [Pod policy](deploy/k8s/network-policy.yaml.tftpl) · [TLS listeners](terraform/modules/compute/alb.tf)

### Identity and secrets

The app profile reads only the platform secret, pulls the project ECR image, performs S3 readiness and attachment operations, and writes project CloudWatch logs. The database profile reads both project secrets and uses S3 backup prefixes. Both profiles attach `AmazonSSMManagedInstanceCore`. GitHub's role trusts the OIDC audience `sts.amazonaws.com` and the repository's ID-qualified subject pattern `repo:iasinskiy@191153043/ci-iassin-zinulla-0337@1489042029:*`. The release jobs enforce the `main` restriction in the workflow. ECR image operations are repository-scoped and `SendCommand` is scoped to the managed server and `AWS-RunShellScript`. Account-level token and discovery operations use wildcard resources. Run Command has root privileges through the SSM agent.

Nodes fetch secrets at boot using instance roles. The k3s server enables Kubernetes secret encryption and populates the `platform` Secret. The init container copies the app files to a memory-backed volume, sets ownership to UID 10001 and mode `0400`, and mounts them read-only for the non-root container. The app drops capabilities, disables privilege escalation and service-account token mounting, and uses a read-only root filesystem. PostgreSQL uses separate `admin`, `app_rw`, `app_ro`, and `repl` roles and the `passwordcheck` hook. Local tests cover the application password policy and the database drill captured the limited roles' denials. A rotation procedure would coordinate database role updates with Secrets Manager versions, regenerate the k3s Secret, roll the application, and verify readiness and replication before retiring the old values. Rotation was outside the captured drills. [Instance profiles](terraform/modules/security_iam/iam.tf) · [OIDC](terraform/github_oidc.tf) · [k3s bootstrap](scripts/user_data_k3s.sh) · [DB roles](scripts/postgres/postgres_roles.sql)

| Security check | Scope and recorded status |
| --- | --- |
| Git history | Gitleaks captured no leaks. The quality job gates on its exit status. |
| Image vulnerabilities | Trivy gates on fixable critical findings. The green release indicates the gate passed for that image. A full finding list and blocked-run screenshot are absent. |
| IaC findings | Trivy reports high and critical configuration findings for review. The workflow makes this report advisory. Finding details were outside the retained captures. |
| Password and database privileges | Minimum 12 characters, symbol optional. Pytest covers the app rules. The failover capture shows read-only writes and read-write DDL denied. A database-side weak-password rejection capture is absent. |
| Network and storage | SG references, DB ACL, private EC2, S3 Block Public Access, encryption, and versioning are configured. |
| IAM and TLS | OIDC uses temporary credentials. TLS 1.2/1.3 policy and imported self-signed certificate provide the lab HTTPS endpoint. Client trust requires explicit certificate configuration outside these lab probes. |

## 7. Observability, Load Testing & Resilience Drills (Milestones M5–M6)

### Dashboard, alarms and request tracing

CloudWatch dashboard `ci-iassin-zinulla-0337-dashboard` charts request counts, load-balancer and target 5xx, p95 target response time, target health, ASG in-service count, and EC2 CPU for the ASG, control plane and database hosts. Kubernetes metrics-server supplies pod CPU to the HPA. The CloudWatch panel uses EC2 CPU, while the HPA evidence comes from `kubectl`. [Dashboard source](terraform/modules/observability/dashboard.tf) · [M6 runbook](docs/M6.md)

| Alarm | Trigger | Threshold rationale |
| --- | --- | --- |
| `ci-iassin-zinulla-0337-alb-5xx-high` | Combined ALB and target 5xx sum >20 in one minute | Detects failures from both the listener path and workloads within a short window |
| `ci-iassin-zinulla-0337-alb-unhealthy-hosts` | Maximum unhealthy target count ≥1 in one minute | Detects the loss of part of the two-worker serving pool |
| `ci-iassin-zinulla-0337-k3s-agents-cpu-high` | ASG average EC2 CPU >80% over five minutes | Flags worker saturation at a higher threshold than the pod HPA target |
| `ci-iassin-zinulla-0337-pg-primary-cpu-high` | Original primary EC2 CPU >80% over five minutes | Flags compute pressure on the original primary. After promotion the dimension still tracks that original EC2 instance. |

Each alarm evaluates one period. The 5xx alarm treats missing data as non-breaching. The other three use `missing`. The console shows four alarms in OK at capture, with no notification actions configured. The unhealthy-host history shows three `OK → ALARM → OK` cycles on 17 December (UTC), including **11:25:05 → 11:28:05** during the worker drill window. The dashboard also shows unhealthy target counts rising and falling. The history capture establishes the observed states, while its summary view leaves the trigger reason for each transition unspecified. [Alarm definitions](terraform/modules/observability/main.tf)

![CloudWatch dashboard showing ALB request load, p95 latency, target health and in-service agents](docs/screenshots/evidence16_m6_dashboard.png)

![Four CloudWatch alarms with configured thresholds and recovered OK states](docs/screenshots/evidence17_m6_alarms.png)

![Unhealthy target alarm history showing repeated transitions to ALARM and back to OK](docs/screenshots/evidence18_m6_alarm_history.png)

The host shipper forwards JSON from CRI logs to `/aws/k3s/ci-iassin-zinulla-0337/app` with 14-day retention and one stream per node. The saved Logs Insights query is `ci-iassin-zinulla-0337/Request trace`. To reproduce the captured `/info` lookup, use the following query against that group. The request returned HTTP 200 and the corresponding captured event reported 0.9 ms of application handling time. [Log shipper](scripts/ship_app_logs.py) · [Saved query](terraform/modules/observability/main.tf)

```sql
fields @timestamp, request_id, method, path, status, duration_ms, @logStream
| filter request_id = "acd5d70434ca4de2"
| sort @timestamp asc
```

![HTTP response with x-request-id and its matching CloudWatch Logs event](docs/screenshots/evidence19_m6_request_trace.png)

### Steady load and HPA

The load driver was configured for **350 requests/s for 240 seconds** over HTTPS against `GET /`. CloudWatch shows a plateau near **21,000 requests per minute**, consistent with the configured rate. HPA grew from the two-pod baseline to **five Ready replicas** spread across both workers. The captured tail of the run shows five replicas after CPU fell below the target, then two pods after downscaling. The driver's final status and unsent counters are absent, so the delivered total is unverified. [Steady load driver](scripts/drills/steady_load.py)

```powershell
$url = terraform -chdir=terraform output -raw alb_url
python scripts/drills/steady_load.py $url --seconds 240 --rps 350
```

![HPA showing five Ready replicas across two workers and the return to two pods](docs/screenshots/evidence20_m6_steady_hpa.png)

### Worker loss and recovery

The controlled drill drained and terminated the `eu-central-1b` worker `i-059cc98aa298fc022` without reducing ASG desired capacity. Timestamped probes show `/readyz` continued returning HTTP 200 through the surviving `eu-central-1a` worker `i-0f13fc746176d3b51`. ASG activity records the replacement launch `i-08b84db84b3bae1c3` in `eu-central-1b`. Final evidence shows two healthy in-service agents, two healthy ALB targets and a Ready app pod on each worker. The exercise demonstrates recovery from worker loss in one AZ with the surviving infrastructure in service. [Worker drill procedure](docs/M6.md)

![Sampled HTTPS 200 probes while the zone B worker was drained and terminated](docs/screenshots/evidence21_m6_az_continuity.png)

![ASG replacement activity, healthy targets and recovered pod placement across both workers](docs/screenshots/evidence22_m6_az_recovery.png)

### PostgreSQL backup, restore and failover (M3)

The PostgreSQL 16 deployment uses asynchronous WAL streaming over TLS to the replica in `eu-central-1b`. Each PostgreSQL node has a dedicated encrypted 10 GiB gp3 data disk. The writable node is scheduled to upload a logical backup to S3 every **2 hours**. DLM snapshots both data disks every **4 hours**. Retention for logical backups and snapshots is **14 days**. These schedules are sized for the **4-hour RPO** when jobs succeed. The captures establish streaming and a successful restore, with no continuous backup-gap history or pre/post-failure data comparison to quantify actual loss.

| Drill | Evidence | Result |
| --- | --- | --- |
| Logical restore from S3 | Fresh archive downloaded and restored to a temporary DB. Snapshot-consistent row counts matched for `bikes` (2), `items` (0) and `trips` (0). | **2 seconds** from download to verification, within the 3,600-second target for the lab fixture |
| PostgreSQL promotion | Former primary fenced per runbook, last replay LSN `0/345F1D0` reported, replica promoted, database write and role permissions verified | **121 seconds** for database recovery against the one-hour target. M4 later used the promoted writer. End-to-end outage through the first application write was outside the timed capture. |
| ClickHouse analytics | Direct query returned an event from `bike_sharing.events`. M4 later recorded matched trip events. | Analytics integration verified on the single EC2 ClickHouse node. The timed backup/restore evidence covers PostgreSQL. |

[Database bootstrap](scripts/postgres/bootstrap.sh) · [Backup script](scripts/postgres/pg_backup.sh) · [Restore and promotion runbook](scripts/drills/README.md)

![Streaming asynchronous replication and PostgreSQL roles](docs/screenshots/evidence04_pg_replication_roles.png)

![ClickHouse events table queried directly on the analytics host](docs/screenshots/evidence05_clickhouse_tables.png)

![S3 backup restoration with matching row counts and a two-second restore](docs/screenshots/evidence06_pg_backup_restore_drill.png)

![PostgreSQL promotion, permission denials and 121-second database failover](docs/screenshots/evidence07_pg_failover_drill.png)

| Operation | Self-hosted PostgreSQL in this project | Managed PostgreSQL comparison |
| --- | --- | --- |
| Backup and recovery | Operator owns dumps, DLM and restore tests | Managed backup and restore features reduce scheduling and recovery plumbing |
| Patching | Operator maintains Ubuntu and PostgreSQL | Provider operates the host and offers database maintenance mechanisms |
| Failover | Operator fences the former primary, promotes the replica and redirects writes | A managed Multi-AZ configuration can automate failover and endpoint handling |
| Monitoring | Project configures EC2 alarms and checks replication through PostgreSQL | Service metrics can supplement application and database monitoring |
| Cost and effort | EC2, EBS and S3 charges plus operator time | Managed instance, storage and availability charges in return for lower operating effort |

The self-hosted design meets the required deployment model and makes the recovery sequence observable from WAL streaming through role validation. The operational burden is manual writer cutover, patching and ongoing verification of backup and replication health.

## 8. FinOps & Cost Analysis

AWS Budgets tracked the monthly `ci-iassin-zinulla-0337-monthly-budget` at **$15.00**. The capture shows **$9.12 used**, a **60.79%** utilization display and a **$16.16 forecast** at capture time. The actual remained $5.88 below the budget. The forecast reflects projected spend at capture, which made teardown after validation important. This budget was configured at the account level outside the Terraform stack.

| Service or billing area | Project cost driver | Actual USD in retained evidence |
| --- | --- | --- |
| EC2 and EBS | ARM64 host hours, encrypted gp3 volumes and PostgreSQL snapshots | Included in aggregate only |
| VPC | One NAT gateway, its public IPv4 allocation and traffic processing | Included in aggregate only |
| Elastic Load Balancing | ALB hours and traffic capacity | Included in aggregate only |
| S3 and ECR | Attachments, versioned logical backups, requests and image storage | Included in aggregate only |
| CloudWatch and Secrets Manager | Logs, dashboard, metric alarms, stored secrets and API calls | Included in aggregate only |
| **Total reported spend** | **AWS Budgets amount used** | **$9.12** |

The available AWS Budgets capture contains a single aggregate. A Cost Explorer export grouped by service and a 24/7 Pricing Calculator estimate were unavailable in the project evidence. A dollar allocation by service or a monthly run-rate comparison would require those records.

The project controlled cost by using small Graviton instances in standard CPU credit mode, sharing one NAT across both private tiers, applying retention and image cleanup policies, and tearing down the ALB, NAT and instances after the lab. A single NAT lowers the number of gateways while concentrating private egress in one AZ. Keeping two small workers running allowed the steady-load and recovery exercises without adding a larger always-on baseline.

![AWS Budgets showing the $15 budget, $9.12 used and $16.16 forecast](docs/screenshots/evidence23_m6_budget_quality.png)

![Terraform formatting and validation, Ruff success and ten passing pytest tests](docs/screenshots/evidence23b_m6_budget_quality.png)

## 9. Teardown & Clean Account Verification (Milestone M7)

The project owner ran `terraform destroy` after recording the silent OBS Studio demo. The current local Terraform state has **zero managed resources and zero outputs**, and `terraform -chdir=terraform state list` returned no entries. The historical outputs in §3 describe the deployment before teardown.

```powershell
# Historical teardown command
terraform -chdir=terraform destroy

# Read-only verification against the resulting local state
terraform -chdir=terraform state list
```

The console screenshot shows all six listed project EC2 instances in **Terminated** state, including the replacement agent from the worker drill. Terraform state confirms the tracked stack was cleared and the console capture confirms EC2 termination. Separately retained DLM snapshots, untracked resources and later billing adjustments require account-side verification. The available evidence contains neither a post-destroy service-by-service inventory nor a timed clean re-apply. [Database teardown notes](scripts/drills/README.md) · [Deployment runbook](docs/M4.md)

![AWS EC2 console showing all six listed project instances terminated](docs/screenshots/evidence24_m7_clean_account.png)

### Well-Architected review

| Pillar | Assessment |
| --- | --- |
| Operational excellence | Terraform and the SHA-based release workflow capture the deployable configuration and link the running app to a commit. SSM runbooks and saved CloudWatch queries support repeatable diagnosis. [M5 release runbook](docs/M5.md) · [M6 monitoring runbook](docs/M6.md) |
| Security | Private hosts, SG references, a DB-subnet ACL and scoped OIDC restrict access paths. The self-signed certificate and broad repository-level trust are lab trade-offs. [SG rules](terraform/modules/security_iam/security_groups.tf) · [OIDC trust](terraform/github_oidc.tf) |
| Reliability | Cross-AZ workers and a streaming standby support worker replacement and database promotion. A single server, NAT and ClickHouse host limit the failure scenarios covered. [ASG recovery](docs/screenshots/evidence22_m6_az_recovery.png) · [Database promotion](docs/screenshots/evidence07_pg_failover_drill.png) |
| Performance efficiency | ARM64 burstable nodes and CPU-based HPA fit a short steady-load lab. The captured peak exercised five Ready replicas across the two workers. [HPA evidence](docs/screenshots/evidence20_m6_steady_hpa.png) |
| Cost optimization | Small instances, one NAT, retention policies and teardown controlled the recorded lab spend. Actual and forecast serve different purposes during the lab. [Budget evidence](docs/screenshots/evidence23_m6_budget_quality.png) |
| Sustainability | Small nodes and removal of the lab stack after use reduced provisioned runtime. Expiration and cleanup rules bound long-lived storage. [Storage rules](terraform/modules/storage_secrets/main.tf) · [Teardown evidence](docs/screenshots/evidence24_m7_clean_account.png) |

### Reflection

Soft hostname spreading was the main operational lesson from the worker drill. After HPA downscale, two Ready pods can end up behind one worker, making target health and pod placement essential prechecks before a zone exercise. In another run, enforce an explicit zone-placement policy appropriate for the availability goal and capture the load driver's final counters, the alarm transition reason, and the first successful application write after database failover. A billing export and final service inventory would make the cost and teardown claims independently auditable.

This report draws on the course assignment, rubric and report template, repository source, M4–M6 runbooks, saved Terraform outputs and the embedded operator captures. Codex assisted with repository inspection, evidence reconciliation and drafting.
