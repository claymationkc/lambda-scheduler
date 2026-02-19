# Lambda Scheduler

Production-grade AWS job scheduler for credit unions and financial institutions. A cloud-native replacement for OpCon/SMA Resource Manager, built to orchestrate automated tasks including file transfers, database operations, and workflow triggers.

## Why This Exists

Traditional enterprise schedulers like OpCon cost $50k+/year and are Windows/on-prem focused. This project provides:

- **Cloud-native architecture** - Built on AWS EventBridge, Lambda, Step Functions
- **Infrastructure as Code** - Both CDK (TypeScript) and Terraform supported
- **File watching** - Direct replacement for SMA Resource Manager
- **Cost efficiency** - Pay only for what you use (Lambda + DynamoDB)
- **Modern integrations** - Easy to extend for SharePoint, APIs, databases

## Architecture

```
                                    ┌─────────────────────────────────────────────────────────┐
                                    │                      TARGETS                            │
                                    │                                                         │
┌─────────────────┐                 │  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐  │
│   EventBridge   │                 │  │    Lambda    │  │     Step     │  │     ECS      │  │
│   Rules (cron)  │                 │  │  Functions   │  │  Functions   │  │    Tasks     │  │
└────────┬────────┘                 │  └──────────────┘  └──────────────┘  └──────────────┘  │
         │                          │         │                 │                 │          │
         ▼                          └─────────┼─────────────────┼─────────────────┼──────────┘
┌─────────────────┐                           │                 │                 │
│    Scheduler    │───────────────────────────┴─────────────────┴─────────────────┘
│     Lambda      │
└────────┬────────┘
         │
         ▼
┌─────────────────┐     ┌─────────────────┐
│    S3 Bucket    │     │     Secrets     │
│  (job configs)  │     │     Manager     │
└─────────────────┘     └─────────────────┘


File Watcher Flow (SMA Resource Manager replacement):

┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│   EventBridge   │────▶│   File Watcher  │────▶│    Scheduler    │
│  (every 5 min)  │     │     Lambda      │     │     Lambda      │
└─────────────────┘     └────────┬────────┘     └─────────────────┘
                                 │
                    ┌────────────┼────────────┐
                    ▼            ▼            ▼
              ┌──────────┐ ┌──────────┐ ┌──────────┐
              │   SFTP   │ │ DynamoDB │ │  Target  │
              │  Server  │ │(tracking)│ │   Job    │
              └──────────┘ └──────────┘ └──────────┘
```

## Current Features

### Core Scheduler
- **Cron Scheduling** - EventBridge rules with full cron expression support
- **Multiple Targets** - Invoke Lambda functions, Step Functions, or ECS tasks
- **S3-Based Config** - Job configurations stored in S3 for easy updates
- **Secrets Management** - Credentials stored securely in AWS Secrets Manager

### SFTP Operations
- **SFTP Transfer Lambda** - Transfer files between SFTP servers
- **Pattern matching** - Filter files by glob patterns (e.g., `*.csv`, `VENDOR_*.txt`)
- **Post-transfer actions** - Delete files after successful transfer

### File Watcher (SMA Resource Manager Replacement)
- **SFTP directory monitoring** - Poll SFTP servers for new files
- **Duplicate detection** - DynamoDB tracking prevents re-processing
- **Stability check** - Wait for files to finish uploading before triggering
- **Pattern matching** - Multiple glob patterns per watch
- **Job triggering** - Automatically invoke jobs when matching files arrive

## Project Structure

```
lambda-scheduler/
├── lambda/
│   ├── scheduler/          # Core scheduler Lambda
│   │   └── handler.py      # Routes jobs to targets
│   ├── sftp-transfer/      # SFTP file transfer Lambda
│   │   └── handler.py      # Transfers files between SFTP servers
│   └── file-watcher/       # File watcher Lambda
│       └── handler.py      # Monitors SFTP for new files
├── cdk/                    # CDK infrastructure (TypeScript)
│   ├── bin/app.ts
│   └── lib/scheduler-stack.ts
├── terraform/              # Terraform infrastructure
│   ├── main.tf
│   ├── variables.tf
│   └── outputs.tf
└── configs/                # Example configurations
```

## Quick Start

### Prerequisites

- AWS CLI configured
- Node.js 18+
- Python 3.12+
- Docker (for Lambda layer builds)

### Deploy with CDK

```bash
cd cdk
npm install
npx cdk deploy -c environment=dev
```

### Deploy with Terraform

```bash
cd terraform
cp example.tfvars terraform.tfvars
terraform init
terraform apply
```

## Usage Examples

### Scheduled Jobs

**CDK:**
```typescript
stack.addScheduledJob({
  jobId: "daily-report",
  description: "Generate daily report at 8 AM UTC",
  schedule: events.Schedule.cron({ hour: "8", minute: "0" }),
  targetType: "lambda",
  targetArn: "arn:aws:lambda:...:function:report-generator",
  payload: { report_type: "daily" },
});
```

**Terraform:**
```hcl
scheduled_jobs = {
  "daily-report" = {
    description = "Generate daily report at 8 AM UTC"
    schedule    = "cron(0 8 * * ? *)"
    target_type = "lambda"
    target_arn  = "arn:aws:lambda:...:function:report-generator"
    payload     = { report_type = "daily" }
  }
}
```

### File Watches

**CDK:**
```typescript
stack.addFileWatch({
  watchId: "vendor-files",
  description: "Watch for vendor CSV files",
  schedule: events.Schedule.rate(cdk.Duration.minutes(5)),
  secretName: "sftp/vendor-server",
  path: "/outbound",
  patterns: ["VENDOR_*.csv", "VENDOR_*.txt"],
  triggerJobId: "process-vendor-file",
  stableSeconds: 60,
});
```

**Terraform:**
```hcl
file_watches = {
  "vendor-files" = {
    description    = "Watch for vendor CSV files"
    schedule       = "rate(5 minutes)"
    secret_name    = "sftp/vendor-server"
    path           = "/outbound"
    patterns       = ["VENDOR_*.csv", "VENDOR_*.txt"]
    trigger_job_id = "process-vendor-file"
    stable_seconds = 60
  }
}
```

### SFTP Credentials

```bash
aws secretsmanager create-secret \
  --name sftp/vendor-server \
  --secret-string '{"host":"sftp.vendor.com","port":22,"username":"user","password":"pass"}'
```

---

## Roadmap

### Phase 1: Core Infrastructure ✅ COMPLETE

- [x] Core scheduler Lambda
- [x] EventBridge cron scheduling
- [x] S3-based job configuration
- [x] SFTP file transfer Lambda
- [x] File watcher Lambda (SMA replacement)
- [x] DynamoDB duplicate detection
- [x] CDK and Terraform support

---

### Phase 2: File Integration Hub

**Goal:** Complete file movement for all credit union integrations

| Feature | Description | Status |
|---------|-------------|--------|
| S3 Landing Zone | SFTP → S3 with event triggers | Planned |
| SharePoint Upload | Microsoft Graph API integration | Planned |
| Network Drives | SMB/CIFS via ECS containers | Planned |
| File Validation | Schema checks, checksums | Planned |
| Archive/Retention | S3 Glacier lifecycle | Planned |

---

### Phase 3: Database Operations

**Goal:** Scheduled queries and file-to-database processing

| Feature | Description | Status |
|---------|-------------|--------|
| Database Query Lambda | Parameterized SQL execution | Planned |
| File-to-DB Processor | CSV/Excel → database upserts | Planned |
| DB-to-File Exporter | Query → CSV → SFTP/SharePoint | Planned |
| Change Tracking | Audit log of all DB changes | Planned |

---

### Phase 4: Workflow Orchestration

**Goal:** Complex multi-step workflows

| Feature | Description | Status |
|---------|-------------|--------|
| Step Function Templates | Pre-built workflow patterns | Planned |
| Job Dependencies | Job B after Job A | Planned |
| Calendar Logic | Business days, holidays, EOM | Planned |
| Conditional Execution | Run based on file/DB state | Planned |

---

### Phase 5: Observability

**Goal:** Production monitoring and operations

| Feature | Description | Status |
|---------|-------------|--------|
| CloudWatch Dashboard | Execution history, metrics | Planned |
| Alerting | SNS for failures/SLA breach | Planned |
| Dead Letter Queues | Failed job capture/retry | Planned |
| Audit Trail | Complete execution history | Planned |

---

### Phase 6: Developer Experience

**Goal:** Easy to use and maintain

| Feature | Description | Status |
|---------|-------------|--------|
| CLI Tool | `scheduler jobs list/trigger` | Planned |
| Config Validation | Pre-deploy schema checks | Planned |
| Local Testing | LocalStack + mock SFTP | Planned |
| Self-Service Portal | Web UI for operators | Stretch |

---

## Comparison with OpCon

| Feature | OpCon | Lambda Scheduler |
|---------|-------|------------------|
| Licensing | $50k+/year | AWS usage only |
| Infrastructure | Windows Server | Serverless |
| Scaling | Manual | Automatic |
| File Watching | SMA Resource Manager | Built-in |
| Deployment | Manual | IaC (CDK/TF) |
| Calendar Logic | Built-in | Phase 4 |
| Job Dependencies | Built-in | Via Step Functions |

---

## Contributing

1. Create a feature branch
2. Make changes
3. `cd cdk && npx cdk synth`
4. `cd terraform && terraform validate`
5. Submit PR

## License

Internal use only.
