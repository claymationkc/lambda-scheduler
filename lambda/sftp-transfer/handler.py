"""
SFTP File Transfer Lambda

Transfers files from one SFTP server to another.
Credentials are stored in AWS Secrets Manager.
"""

import fnmatch
import io
import json
import logging
import os
from typing import Any

import boto3
import paramiko
from botocore.exceptions import ClientError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

secrets_client = boto3.client("secretsmanager")


class SFTPTransferError(Exception):
    """Base exception for SFTP transfer errors."""

    pass


def get_secret(secret_name: str) -> dict[str, Any]:
    """Retrieve SFTP credentials from Secrets Manager."""
    try:
        response = secrets_client.get_secret_value(SecretId=secret_name)
        return json.loads(response["SecretString"])
    except ClientError as e:
        raise SFTPTransferError(f"Failed to retrieve secret {secret_name}: {e}")


def create_sftp_client(
    host: str,
    port: int,
    username: str,
    password: str | None = None,
    private_key: str | None = None,
) -> paramiko.SFTPClient:
    """Create and return an SFTP client connection."""
    transport = paramiko.Transport((host, port))

    try:
        if private_key:
            # Load private key from string
            key_file = io.StringIO(private_key)
            pkey = paramiko.RSAKey.from_private_key(key_file)
            transport.connect(username=username, pkey=pkey)
        elif password:
            transport.connect(username=username, password=password)
        else:
            raise SFTPTransferError("Either password or private_key is required")

        return paramiko.SFTPClient.from_transport(transport)
    except Exception as e:
        transport.close()
        raise SFTPTransferError(f"Failed to connect to {host}:{port}: {e}")


def list_files(sftp: paramiko.SFTPClient, path: str, pattern: str) -> list[str]:
    """List files in a directory matching a pattern."""
    try:
        files = sftp.listdir(path)
        return [f for f in files if fnmatch.fnmatch(f, pattern)]
    except IOError as e:
        raise SFTPTransferError(f"Failed to list files in {path}: {e}")


def transfer_file(
    source_sftp: paramiko.SFTPClient,
    dest_sftp: paramiko.SFTPClient,
    source_path: str,
    dest_path: str,
    filename: str,
) -> None:
    """Transfer a single file from source to destination SFTP."""
    source_file = f"{source_path}/{filename}".replace("//", "/")
    dest_file = f"{dest_path}/{filename}".replace("//", "/")

    logger.info(f"Transferring: {source_file} -> {dest_file}")

    # Download to memory buffer
    buffer = io.BytesIO()
    try:
        source_sftp.getfo(source_file, buffer)
    except IOError as e:
        raise SFTPTransferError(f"Failed to download {source_file}: {e}")

    # Upload from buffer
    buffer.seek(0)
    try:
        dest_sftp.putfo(buffer, dest_file)
    except IOError as e:
        raise SFTPTransferError(f"Failed to upload {dest_file}: {e}")

    logger.info(f"Successfully transferred: {filename}")


def handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    """
    Main Lambda handler for SFTP file transfer.

    Expected payload structure:
    {
        "source": {
            "secret_name": "sftp/source-server",
            "path": "/outbound",
            "pattern": "*.csv"
        },
        "destination": {
            "secret_name": "sftp/dest-server",
            "path": "/inbound"
        },
        "delete_after_transfer": false
    }

    Secret structure in Secrets Manager:
    {
        "host": "sftp.example.com",
        "port": 22,
        "username": "user",
        "password": "pass",       // or use private_key
        "private_key": "-----BEGIN RSA PRIVATE KEY-----..."
    }
    """
    logger.info(f"Received event: {json.dumps(event)}")

    # Extract configuration
    source_config = event.get("source", {})
    dest_config = event.get("destination", {})
    delete_after = event.get("delete_after_transfer", False)

    if not source_config.get("secret_name") or not dest_config.get("secret_name"):
        raise SFTPTransferError("source.secret_name and destination.secret_name are required")

    # Get credentials from Secrets Manager
    source_creds = get_secret(source_config["secret_name"])
    dest_creds = get_secret(dest_config["secret_name"])

    source_path = source_config.get("path", "/")
    dest_path = dest_config.get("path", "/")
    file_pattern = source_config.get("pattern", "*")

    source_sftp = None
    dest_sftp = None
    transferred_files = []
    failed_files = []

    try:
        # Connect to source SFTP
        logger.info(f"Connecting to source: {source_creds['host']}")
        source_sftp = create_sftp_client(
            host=source_creds["host"],
            port=source_creds.get("port", 22),
            username=source_creds["username"],
            password=source_creds.get("password"),
            private_key=source_creds.get("private_key"),
        )

        # Connect to destination SFTP
        logger.info(f"Connecting to destination: {dest_creds['host']}")
        dest_sftp = create_sftp_client(
            host=dest_creds["host"],
            port=dest_creds.get("port", 22),
            username=dest_creds["username"],
            password=dest_creds.get("password"),
            private_key=dest_creds.get("private_key"),
        )

        # Ensure destination directory exists
        try:
            dest_sftp.stat(dest_path)
        except IOError:
            logger.info(f"Creating destination directory: {dest_path}")
            dest_sftp.mkdir(dest_path)

        # List and transfer files
        files = list_files(source_sftp, source_path, file_pattern)
        logger.info(f"Found {len(files)} files matching pattern '{file_pattern}'")

        for filename in files:
            try:
                transfer_file(source_sftp, dest_sftp, source_path, dest_path, filename)
                transferred_files.append(filename)

                # Delete from source if configured
                if delete_after:
                    source_file = f"{source_path}/{filename}".replace("//", "/")
                    source_sftp.remove(source_file)
                    logger.info(f"Deleted source file: {source_file}")

            except SFTPTransferError as e:
                logger.error(f"Failed to transfer {filename}: {e}")
                failed_files.append({"file": filename, "error": str(e)})

    finally:
        # Clean up connections
        if source_sftp:
            source_sftp.close()
        if dest_sftp:
            dest_sftp.close()

    result = {
        "status": "completed",
        "transferred": len(transferred_files),
        "failed": len(failed_files),
        "files": {
            "transferred": transferred_files,
            "failed": failed_files,
        },
    }

    logger.info(f"Transfer complete: {result}")

    if failed_files and not transferred_files:
        raise SFTPTransferError(f"All transfers failed: {failed_files}")

    return result
