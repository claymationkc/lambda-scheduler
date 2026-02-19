"""
File Watcher Lambda

Polls SFTP servers for new files matching patterns and triggers jobs
when new files are detected. Uses DynamoDB to track seen files.
"""

import fnmatch
import hashlib
import json
import logging
import os
from datetime import datetime, timezone
from typing import Any

import boto3
import paramiko
from botocore.exceptions import ClientError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

# Initialize clients
secrets_client = boto3.client("secretsmanager")
dynamodb = boto3.resource("dynamodb")
lambda_client = boto3.client("lambda")
sfn_client = boto3.client("stepfunctions")

# Environment variables
SEEN_FILES_TABLE = os.environ.get("SEEN_FILES_TABLE")
SCHEDULER_FUNCTION = os.environ.get("SCHEDULER_FUNCTION")


class FileWatcherError(Exception):
    """Base exception for file watcher errors."""

    pass


def get_secret(secret_name: str) -> dict[str, Any]:
    """Retrieve SFTP credentials from Secrets Manager."""
    try:
        response = secrets_client.get_secret_value(SecretId=secret_name)
        return json.loads(response["SecretString"])
    except ClientError as e:
        raise FileWatcherError(f"Failed to retrieve secret {secret_name}: {e}")


def create_sftp_client(creds: dict[str, Any]) -> paramiko.SFTPClient:
    """Create and return an SFTP client connection."""
    import io

    host = creds["host"]
    port = creds.get("port", 22)
    username = creds["username"]
    password = creds.get("password")
    private_key = creds.get("private_key")

    transport = paramiko.Transport((host, port))

    try:
        if private_key:
            key_file = io.StringIO(private_key)
            pkey = paramiko.RSAKey.from_private_key(key_file)
            transport.connect(username=username, pkey=pkey)
        elif password:
            transport.connect(username=username, password=password)
        else:
            raise FileWatcherError("Either password or private_key is required")

        return paramiko.SFTPClient.from_transport(transport)
    except Exception as e:
        transport.close()
        raise FileWatcherError(f"Failed to connect to {host}:{port}: {e}")


def generate_file_id(watch_id: str, filename: str, mtime: float, size: int) -> str:
    """Generate a unique ID for a file based on its attributes."""
    content = f"{watch_id}:{filename}:{mtime}:{size}"
    return hashlib.sha256(content.encode()).hexdigest()[:32]


def is_file_seen(table, watch_id: str, file_id: str) -> bool:
    """Check if a file has already been processed."""
    try:
        response = table.get_item(
            Key={
                "watch_id": watch_id,
                "file_id": file_id,
            }
        )
        return "Item" in response
    except ClientError as e:
        logger.error(f"Error checking seen file: {e}")
        return False


def mark_file_seen(
    table,
    watch_id: str,
    file_id: str,
    filename: str,
    triggered_job: str,
) -> None:
    """Mark a file as seen in DynamoDB."""
    try:
        table.put_item(
            Item={
                "watch_id": watch_id,
                "file_id": file_id,
                "filename": filename,
                "triggered_job": triggered_job,
                "seen_at": datetime.now(timezone.utc).isoformat(),
                "ttl": int(datetime.now(timezone.utc).timestamp()) + (90 * 24 * 60 * 60),  # 90 days
            }
        )
    except ClientError as e:
        logger.error(f"Error marking file as seen: {e}")


def trigger_job(job_id: str, file_info: dict[str, Any]) -> dict[str, Any]:
    """Trigger a job via the scheduler Lambda."""
    if not SCHEDULER_FUNCTION:
        raise FileWatcherError("SCHEDULER_FUNCTION environment variable not set")

    payload = {
        "job_id": job_id,
        "trigger": "file_watcher",
        "file_info": file_info,
    }

    logger.info(f"Triggering job {job_id} for file {file_info['filename']}")

    response = lambda_client.invoke(
        FunctionName=SCHEDULER_FUNCTION,
        InvocationType="Event",
        Payload=json.dumps(payload),
    )

    return {
        "status_code": response["StatusCode"],
        "job_id": job_id,
    }


def process_watch_config(watch_config: dict[str, Any], table) -> dict[str, Any]:
    """Process a single watch configuration."""
    watch_id = watch_config["watch_id"]
    secret_name = watch_config["secret_name"]
    path = watch_config.get("path", "/")
    patterns = watch_config.get("patterns", ["*"])
    trigger_job_id = watch_config["trigger_job_id"]
    stable_seconds = watch_config.get("stable_seconds", 60)

    if isinstance(patterns, str):
        patterns = [patterns]

    logger.info(f"Processing watch: {watch_id} on path {path}")

    # Get SFTP credentials and connect
    creds = get_secret(secret_name)
    sftp = None
    results = {
        "watch_id": watch_id,
        "files_checked": 0,
        "new_files": [],
        "triggered_jobs": [],
        "errors": [],
    }

    try:
        sftp = create_sftp_client(creds)

        # List files in the directory
        try:
            file_attrs = sftp.listdir_attr(path)
        except IOError as e:
            results["errors"].append(f"Failed to list directory {path}: {e}")
            return results

        now = datetime.now(timezone.utc).timestamp()

        for attr in file_attrs:
            # Skip directories
            if attr.st_mode and (attr.st_mode & 0o40000):
                continue

            filename = attr.filename
            results["files_checked"] += 1

            # Check if file matches any pattern
            matches_pattern = any(fnmatch.fnmatch(filename, p) for p in patterns)
            if not matches_pattern:
                continue

            # Check if file is stable (not being written to)
            mtime = attr.st_mtime or 0
            if (now - mtime) < stable_seconds:
                logger.debug(f"File {filename} is still being written, skipping")
                continue

            # Generate file ID and check if seen
            file_id = generate_file_id(watch_id, filename, mtime, attr.st_size or 0)

            if is_file_seen(table, watch_id, file_id):
                continue

            # New file detected!
            logger.info(f"New file detected: {filename}")

            file_info = {
                "filename": filename,
                "path": f"{path}/{filename}".replace("//", "/"),
                "size": attr.st_size,
                "mtime": mtime,
                "watch_id": watch_id,
                "sftp_host": creds["host"],
                "secret_name": secret_name,
            }

            results["new_files"].append(filename)

            # Trigger the job
            try:
                trigger_result = trigger_job(trigger_job_id, file_info)
                results["triggered_jobs"].append({
                    "job_id": trigger_job_id,
                    "file": filename,
                    "status": "triggered",
                })

                # Mark file as seen
                mark_file_seen(table, watch_id, file_id, filename, trigger_job_id)

            except Exception as e:
                logger.error(f"Failed to trigger job for {filename}: {e}")
                results["errors"].append(f"Failed to trigger job for {filename}: {e}")

    except FileWatcherError as e:
        results["errors"].append(str(e))
    finally:
        if sftp:
            sftp.close()

    return results


def handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    """
    Main Lambda handler for file watching.

    Can be invoked two ways:
    1. Scheduled invocation - reads watch configs from event or environment
    2. Direct invocation with watch configs in payload

    Expected event format:
    {
        "watches": [
            {
                "watch_id": "vendor-files",
                "secret_name": "sftp/vendor-server",
                "path": "/outbound",
                "patterns": ["VENDOR_*.csv", "VENDOR_*.txt"],
                "trigger_job_id": "process-vendor-file",
                "stable_seconds": 60
            }
        ]
    }
    """
    logger.info(f"File watcher invoked with event: {json.dumps(event)}")

    if not SEEN_FILES_TABLE:
        raise FileWatcherError("SEEN_FILES_TABLE environment variable not set")

    table = dynamodb.Table(SEEN_FILES_TABLE)

    watches = event.get("watches", [])
    if not watches:
        logger.warning("No watch configurations provided")
        return {"status": "no_watches", "results": []}

    results = []
    for watch_config in watches:
        try:
            result = process_watch_config(watch_config, table)
            results.append(result)
        except Exception as e:
            logger.error(f"Error processing watch {watch_config.get('watch_id')}: {e}")
            results.append({
                "watch_id": watch_config.get("watch_id", "unknown"),
                "error": str(e),
            })

    # Summary
    total_new_files = sum(len(r.get("new_files", [])) for r in results)
    total_triggered = sum(len(r.get("triggered_jobs", [])) for r in results)
    total_errors = sum(len(r.get("errors", [])) for r in results)

    summary = {
        "status": "completed",
        "watches_processed": len(results),
        "new_files_detected": total_new_files,
        "jobs_triggered": total_triggered,
        "errors": total_errors,
        "results": results,
    }

    logger.info(f"File watcher completed: {total_new_files} new files, {total_triggered} jobs triggered")

    return summary
