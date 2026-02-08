"""
AWS Lambda Scheduler - Main Handler

Triggered by EventBridge rules, reads job config from S3, and invokes
the appropriate target (Lambda, Step Functions, or ECS).
"""

import json
import logging
import os
from typing import Any

import boto3
from botocore.exceptions import ClientError

# Configure structured logging
logger = logging.getLogger()
logger.setLevel(logging.INFO)

# Initialize clients
s3_client = boto3.client("s3")
lambda_client = boto3.client("lambda")
sfn_client = boto3.client("stepfunctions")
ecs_client = boto3.client("ecs")

# Environment variables
CONFIG_BUCKET = os.environ.get("CONFIG_BUCKET")


class SchedulerError(Exception):
    """Base exception for scheduler errors."""

    pass


class ConfigNotFoundError(SchedulerError):
    """Raised when job config is not found in S3."""

    pass


class InvalidTargetError(SchedulerError):
    """Raised when target type is invalid or missing required config."""

    pass


def get_job_config(job_id: str) -> dict[str, Any]:
    """Fetch job configuration from S3."""
    if not CONFIG_BUCKET:
        raise SchedulerError("CONFIG_BUCKET environment variable not set")

    key = f"jobs/{job_id}.json"

    try:
        response = s3_client.get_object(Bucket=CONFIG_BUCKET, Key=key)
        config = json.loads(response["Body"].read().decode("utf-8"))
        logger.info(f"Loaded config for job: {job_id}")
        return config
    except ClientError as e:
        if e.response["Error"]["Code"] == "NoSuchKey":
            raise ConfigNotFoundError(f"Config not found for job: {job_id}")
        raise SchedulerError(f"Failed to fetch config: {e}")


def invoke_lambda(config: dict[str, Any]) -> dict[str, Any]:
    """Invoke a Lambda function."""
    target_arn = config.get("target_arn")
    payload = config.get("payload", {})

    if not target_arn:
        raise InvalidTargetError("target_arn is required for lambda invocation")

    logger.info(f"Invoking Lambda: {target_arn}")

    response = lambda_client.invoke(
        FunctionName=target_arn,
        InvocationType="Event",  # Async invocation
        Payload=json.dumps(payload),
    )

    return {
        "status_code": response["StatusCode"],
        "request_id": response.get("ResponseMetadata", {}).get("RequestId"),
    }


def start_step_function(config: dict[str, Any]) -> dict[str, Any]:
    """Start a Step Functions state machine execution."""
    target_arn = config.get("target_arn")
    payload = config.get("payload", {})
    job_id = config.get("job_id", "unknown")

    if not target_arn:
        raise InvalidTargetError("target_arn is required for step function execution")

    logger.info(f"Starting Step Function: {target_arn}")

    # Generate unique execution name
    import time

    execution_name = f"{job_id}-{int(time.time() * 1000)}"

    response = sfn_client.start_execution(
        stateMachineArn=target_arn,
        name=execution_name,
        input=json.dumps(payload),
    )

    return {
        "execution_arn": response["executionArn"],
        "start_date": str(response["startDate"]),
    }


def run_ecs_task(config: dict[str, Any]) -> dict[str, Any]:
    """Run an ECS task."""
    ecs_config = config.get("ecs_config", {})

    cluster_arn = ecs_config.get("cluster_arn")
    task_definition = ecs_config.get("task_definition")
    subnet_ids = ecs_config.get("subnet_ids", [])
    security_group_ids = ecs_config.get("security_group_ids", [])

    if not cluster_arn or not task_definition:
        raise InvalidTargetError(
            "ecs_config requires cluster_arn and task_definition"
        )

    logger.info(f"Running ECS task: {task_definition} on cluster: {cluster_arn}")

    # Build network configuration for Fargate
    network_config = {}
    if subnet_ids:
        network_config = {
            "awsvpcConfiguration": {
                "subnets": subnet_ids,
                "securityGroups": security_group_ids,
                "assignPublicIp": "DISABLED",
            }
        }

    run_task_params = {
        "cluster": cluster_arn,
        "taskDefinition": task_definition,
        "launchType": "FARGATE",
        "count": 1,
    }

    if network_config:
        run_task_params["networkConfiguration"] = network_config

    # Pass payload as container overrides if provided
    payload = config.get("payload")
    if payload:
        run_task_params["overrides"] = {
            "containerOverrides": [
                {
                    "name": ecs_config.get("container_name", "app"),
                    "environment": [
                        {"name": "JOB_PAYLOAD", "value": json.dumps(payload)}
                    ],
                }
            ]
        }

    response = ecs_client.run_task(**run_task_params)

    if response.get("failures"):
        failure = response["failures"][0]
        raise SchedulerError(
            f"ECS task failed to start: {failure.get('reason', 'Unknown error')}"
        )

    tasks = response.get("tasks", [])
    if tasks:
        return {
            "task_arn": tasks[0]["taskArn"],
            "cluster_arn": cluster_arn,
        }

    raise SchedulerError("ECS task started but no task ARN returned")


def handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    """
    Main Lambda handler.

    Expected event format from EventBridge:
    {
        "job_id": "my-job-id"
    }
    """
    logger.info(f"Received event: {json.dumps(event)}")

    # Extract job_id from EventBridge event
    job_id = event.get("job_id")
    if not job_id:
        # Check if it's wrapped in detail (EventBridge format)
        detail = event.get("detail", {})
        job_id = detail.get("job_id")

    if not job_id:
        raise SchedulerError("job_id not found in event")

    # Fetch job configuration
    config = get_job_config(job_id)

    # Check if job is enabled
    if not config.get("enabled", True):
        logger.info(f"Job {job_id} is disabled, skipping execution")
        return {"status": "skipped", "reason": "Job is disabled"}

    # Route to appropriate target
    target_type = config.get("target_type")

    logger.info(f"Executing job {job_id} with target type: {target_type}")

    if target_type == "lambda":
        result = invoke_lambda(config)
    elif target_type == "step_function":
        result = start_step_function(config)
    elif target_type == "ecs":
        result = run_ecs_task(config)
    else:
        raise InvalidTargetError(f"Unknown target type: {target_type}")

    logger.info(f"Job {job_id} executed successfully: {result}")

    return {
        "status": "success",
        "job_id": job_id,
        "target_type": target_type,
        "result": result,
    }
