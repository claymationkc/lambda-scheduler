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
