#!/usr/bin/env node
import "source-map-support/register";
import * as cdk from "aws-cdk-lib";
import * as events from "aws-cdk-lib/aws-events";
import { SchedulerStack } from "../lib/scheduler-stack";

const app = new cdk.App();

const environment = app.node.tryGetContext("environment") || "dev";

const stack = new SchedulerStack(app, `LambdaScheduler-${environment}`, {
  environment,
  env: {
    account: process.env.CDK_DEFAULT_ACCOUNT,
    region: process.env.CDK_DEFAULT_REGION,
  },
});

// Example: Add a scheduled job that invokes a Lambda function daily at 8 AM UTC
// Uncomment and modify to add your own jobs:
//
// stack.addScheduledJob({
//   jobId: "daily-report",
//   description: "Generate daily sales report at 8 AM UTC",
//   schedule: events.Schedule.cron({ hour: "8", minute: "0" }),
//   targetType: "lambda",
//   targetArn: "arn:aws:lambda:us-east-1:123456789012:function:report-generator",
//   payload: {
//     report_type: "daily",
//     format: "pdf",
//   },
// });

// Example: Step Function execution every Sunday at midnight
// stack.addScheduledJob({
//   jobId: "weekly-etl",
//   description: "Run weekly ETL pipeline",
//   schedule: events.Schedule.cron({ weekDay: "SUN", hour: "0", minute: "0" }),
//   targetType: "step_function",
//   targetArn: "arn:aws:states:us-east-1:123456789012:stateMachine:etl-pipeline",
// });

// Example: ECS task every hour
// stack.addScheduledJob({
//   jobId: "hourly-sync",
//   description: "Sync data every hour",
//   schedule: events.Schedule.rate(cdk.Duration.hours(1)),
//   targetType: "ecs",
//   targetArn: "",
//   ecsConfig: {
//     clusterArn: "arn:aws:ecs:us-east-1:123456789012:cluster/main",
//     taskDefinition: "arn:aws:ecs:us-east-1:123456789012:task-definition/sync:1",
//     subnetIds: ["subnet-12345678"],
//     securityGroupIds: ["sg-12345678"],
//   },
// });

// Example: SFTP file transfer every 15 minutes
// Requires secrets in Secrets Manager: sftp/source-server and sftp/dest-server
// stack.addScheduledJob({
//   jobId: "sftp-file-sync",
//   description: "Transfer files from source SFTP to destination SFTP",
//   schedule: events.Schedule.rate(cdk.Duration.minutes(15)),
//   targetType: "lambda",
//   targetArn: stack.sftpTransferFunction.functionArn,
//   payload: {
//     source: {
//       secret_name: "sftp/source-server",
//       path: "/outbound",
//       pattern: "*.csv",
//     },
//     destination: {
//       secret_name: "sftp/dest-server",
//       path: "/inbound",
//     },
//     delete_after_transfer: true,
//   },
// });

// =============================================================================
// File Watches (SMA Resource Manager replacement)
// =============================================================================
// Monitor SFTP directories for new files and trigger jobs when files arrive

// Example: Watch for vendor files and trigger processing job
// stack.addFileWatch({
//   watchId: "vendor-files",
//   description: "Watch for new vendor CSV files",
//   schedule: events.Schedule.rate(cdk.Duration.minutes(5)),
//   secretName: "sftp/vendor-server",
//   path: "/outbound",
//   patterns: ["VENDOR_*.csv", "VENDOR_*.txt"],
//   triggerJobId: "process-vendor-file",
//   stableSeconds: 60,
// });

// Example: Watch for bank statement files
// stack.addFileWatch({
//   watchId: "bank-statements",
//   description: "Watch for daily bank statement files",
//   schedule: events.Schedule.rate(cdk.Duration.minutes(15)),
//   secretName: "sftp/bank-server",
//   path: "/statements",
//   patterns: ["STMT_*.csv"],
//   triggerJobId: "import-bank-statement",
//   stableSeconds: 120,
// });

// Example: Watch for member data exports from core system
// stack.addFileWatch({
//   watchId: "member-exports",
//   description: "Watch for member data export files from core",
//   schedule: events.Schedule.rate(cdk.Duration.minutes(10)),
//   secretName: "sftp/core-system",
//   path: "/exports/members",
//   patterns: ["MEMBER_EXPORT_*.dat", "MEMBER_*.csv"],
//   triggerJobId: "process-member-export",
//   stableSeconds: 300, // Large files, wait 5 minutes
// });
