import * as cdk from "aws-cdk-lib";
import * as s3 from "aws-cdk-lib/aws-s3";
import * as lambda from "aws-cdk-lib/aws-lambda";
import * as iam from "aws-cdk-lib/aws-iam";
import * as logs from "aws-cdk-lib/aws-logs";
import * as events from "aws-cdk-lib/aws-events";
import * as targets from "aws-cdk-lib/aws-events-targets";
import * as s3deploy from "aws-cdk-lib/aws-s3-deployment";
import { Construct } from "constructs";
import * as path from "path";

export interface SchedulerStackProps extends cdk.StackProps {
  environment: string;
}

export interface ScheduledJobConfig {
  jobId: string;
  description: string;
  schedule: events.Schedule;
  targetType: "lambda" | "step_function" | "ecs";
  targetArn: string;
  payload?: Record<string, unknown>;
  ecsConfig?: {
    clusterArn: string;
    taskDefinition: string;
    subnetIds: string[];
    securityGroupIds: string[];
    containerName?: string;
  };
  enabled?: boolean;
}

export class SchedulerStack extends cdk.Stack {
  public readonly configBucket: s3.Bucket;
  public readonly schedulerFunction: lambda.Function;
  public readonly sftpTransferFunction: lambda.Function;

  constructor(scope: Construct, id: string, props: SchedulerStackProps) {
    super(scope, id, props);

    const { environment } = props;

    // S3 bucket for job configurations
    this.configBucket = new s3.Bucket(this, "ConfigBucket", {
      bucketName: `lambda-scheduler-configs-${environment}-${this.account}`,
      versioned: true,
      encryption: s3.BucketEncryption.S3_MANAGED,
      blockPublicAccess: s3.BlockPublicAccess.BLOCK_ALL,
      removalPolicy:
        environment === "prod"
          ? cdk.RemovalPolicy.RETAIN
          : cdk.RemovalPolicy.DESTROY,
      autoDeleteObjects: environment !== "prod",
    });

    // CloudWatch log group for scheduler Lambda
    const logGroup = new logs.LogGroup(this, "SchedulerLogGroup", {
      logGroupName: `/aws/lambda/scheduler-${environment}`,
      retention: logs.RetentionDays.ONE_MONTH,
      removalPolicy: cdk.RemovalPolicy.DESTROY,
    });

    // IAM role for the scheduler Lambda
    const schedulerRole = new iam.Role(this, "SchedulerRole", {
      assumedBy: new iam.ServicePrincipal("lambda.amazonaws.com"),
      description: "Role for Lambda Scheduler function",
    });

    // Basic Lambda execution permissions
    schedulerRole.addManagedPolicy(
      iam.ManagedPolicy.fromAwsManagedPolicyName(
        "service-role/AWSLambdaBasicExecutionRole"
      )
    );

    // S3 read permissions for config bucket
    this.configBucket.grantRead(schedulerRole);

    // Permissions to invoke other Lambda functions
    schedulerRole.addToPolicy(
      new iam.PolicyStatement({
        effect: iam.Effect.ALLOW,
        actions: ["lambda:InvokeFunction"],
        resources: ["*"],
      })
    );

    // Permissions to start Step Function executions
    schedulerRole.addToPolicy(
      new iam.PolicyStatement({
        effect: iam.Effect.ALLOW,
        actions: ["states:StartExecution"],
        resources: ["*"],
      })
    );

    // Permissions to run ECS tasks
    schedulerRole.addToPolicy(
      new iam.PolicyStatement({
        effect: iam.Effect.ALLOW,
        actions: ["ecs:RunTask"],
        resources: ["*"],
      })
    );

    // ECS task role pass permission
    schedulerRole.addToPolicy(
      new iam.PolicyStatement({
        effect: iam.Effect.ALLOW,
        actions: ["iam:PassRole"],
        resources: ["*"],
        conditions: {
          StringLike: {
            "iam:PassedToService": "ecs-tasks.amazonaws.com",
          },
        },
      })
    );

    // Scheduler Lambda function
    this.schedulerFunction = new lambda.Function(this, "SchedulerFunction", {
      functionName: `scheduler-${environment}`,
      runtime: lambda.Runtime.PYTHON_3_12,
      handler: "handler.handler",
      code: lambda.Code.fromAsset(
        path.join(__dirname, "../../lambda/scheduler")
      ),
      role: schedulerRole,
      timeout: cdk.Duration.minutes(5),
      memorySize: 256,
      environment: {
        CONFIG_BUCKET: this.configBucket.bucketName,
        ENVIRONMENT: environment,
      },
      logGroup: logGroup,
    });

    // SFTP Transfer Lambda
    const sftpLogGroup = new logs.LogGroup(this, "SftpTransferLogGroup", {
      logGroupName: `/aws/lambda/sftp-transfer-${environment}`,
      retention: logs.RetentionDays.ONE_MONTH,
      removalPolicy: cdk.RemovalPolicy.DESTROY,
    });

    const sftpRole = new iam.Role(this, "SftpTransferRole", {
      assumedBy: new iam.ServicePrincipal("lambda.amazonaws.com"),
      description: "Role for SFTP Transfer Lambda function",
    });

    sftpRole.addManagedPolicy(
      iam.ManagedPolicy.fromAwsManagedPolicyName(
        "service-role/AWSLambdaBasicExecutionRole"
      )
    );

    // Permissions to read SFTP credentials from Secrets Manager
    sftpRole.addToPolicy(
      new iam.PolicyStatement({
        effect: iam.Effect.ALLOW,
        actions: ["secretsmanager:GetSecretValue"],
        resources: [`arn:aws:secretsmanager:${this.region}:${this.account}:secret:sftp/*`],
      })
    );

    this.sftpTransferFunction = new lambda.Function(this, "SftpTransferFunction", {
      functionName: `sftp-transfer-${environment}`,
      runtime: lambda.Runtime.PYTHON_3_12,
      handler: "handler.handler",
      code: lambda.Code.fromAsset(
        path.join(__dirname, "../../lambda/sftp-transfer"),
        {
          bundling: {
            image: lambda.Runtime.PYTHON_3_12.bundlingImage,
            command: [
              "bash",
              "-c",
              "pip install -r requirements.txt -t /asset-output && cp -r . /asset-output",
            ],
          },
        }
      ),
      role: sftpRole,
      timeout: cdk.Duration.minutes(10),
      memorySize: 512,
      environment: {
        ENVIRONMENT: environment,
      },
      logGroup: sftpLogGroup,
    });

    // Outputs
    new cdk.CfnOutput(this, "ConfigBucketName", {
      value: this.configBucket.bucketName,
      description: "S3 bucket for job configurations",
    });

    new cdk.CfnOutput(this, "SchedulerFunctionArn", {
      value: this.schedulerFunction.functionArn,
      description: "Scheduler Lambda function ARN",
    });

    new cdk.CfnOutput(this, "SftpTransferFunctionArn", {
      value: this.sftpTransferFunction.functionArn,
      description: "SFTP Transfer Lambda function ARN",
    });
  }

  /**
   * Add a scheduled job to the scheduler.
   *
   * This creates:
   * 1. An EventBridge rule with the specified schedule
   * 2. Uploads the job config to S3
   *
   * @param config The job configuration
   */
  public addScheduledJob(config: ScheduledJobConfig): events.Rule {
    const {
      jobId,
      description,
      schedule,
      targetType,
      targetArn,
      payload,
      ecsConfig,
      enabled = true,
    } = config;

    // Create EventBridge rule
    const rule = new events.Rule(this, `Rule-${jobId}`, {
      ruleName: `scheduler-${jobId}`,
      description,
      schedule,
      enabled,
    });

    // Add Lambda as target with job_id input
    rule.addTarget(
      new targets.LambdaFunction(this.schedulerFunction, {
        event: events.RuleTargetInput.fromObject({
          job_id: jobId,
        }),
      })
    );

    // Build job config for S3
    const jobConfig: Record<string, unknown> = {
      job_id: jobId,
      description,
      target_type: targetType,
      target_arn: targetArn,
      payload: payload || {},
      enabled,
    };

    if (ecsConfig) {
      jobConfig.ecs_config = {
        cluster_arn: ecsConfig.clusterArn,
        task_definition: ecsConfig.taskDefinition,
        subnet_ids: ecsConfig.subnetIds,
        security_group_ids: ecsConfig.securityGroupIds,
        container_name: ecsConfig.containerName || "app",
      };
    }

    // Deploy job config to S3
    new s3deploy.BucketDeployment(this, `Config-${jobId}`, {
      sources: [
        s3deploy.Source.jsonData(`jobs/${jobId}.json`, jobConfig),
      ],
      destinationBucket: this.configBucket,
      prune: false, // Don't delete other configs
    });

    return rule;
  }
}
