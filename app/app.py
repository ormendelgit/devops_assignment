"""
Simple Flask web app.

- GET /          -> list of running containers, read from the local Docker engine
                    (needs /var/run/docker.sock mounted into the container)
- GET /health    -> liveness/readiness check
- GET /publish   -> pushes N messages to RabbitMQ (used to demo KEDA scaling in K8s)
- GET /cpu       -> burns CPU for a few ms (used to demo KEDA CPU scaling in K8s)

Every response also shows the request headers that Nginx injects
(X-Real-IP / X-Forwarded-For), so you can prove the proxy works.
"""
import os
import socket
import time

import docker
import pika
from flask import Flask, jsonify, request

app = Flask(__name__)

RABBITMQ_URL = os.getenv("RABBITMQ_URL", "amqp://guest:guest@rabbitmq:5672/")
QUEUE_NAME = os.getenv("QUEUE_NAME", "tasks")


def client_info():
    """The source IP as Nginx passed it to us, plus who actually connected."""
    return {
        "x_real_ip": request.headers.get("X-Real-IP"),
        "x_forwarded_for": request.headers.get("X-Forwarded-For"),
        "remote_addr": request.remote_addr,  # this is the Nginx container's IP
    }


@app.get("/")
def list_containers():
    containers, error = [], None
    try:
        client = docker.from_env()  # talks to unix:///var/run/docker.sock
        for c in client.containers.list():  # running containers only
            containers.append({
                "id": c.short_id,
                "name": c.name,
                "image": c.attrs["Config"]["Image"],
                "status": c.status,
            })
    except Exception as exc:  # e.g. in K8s there is no Docker socket
        error = f"Cannot reach the Docker engine: {exc}"

    return jsonify(
        hostname=socket.gethostname(),
        count=len(containers),
        containers=containers,
        error=error,
        client=client_info(),
    )


@app.get("/health")
def health():
    return jsonify(status="ok")


@app.get("/publish")
def publish():
    count = min(int(request.args.get("count", 10)), 10000)
    connection = pika.BlockingConnection(pika.URLParameters(RABBITMQ_URL))
    channel = connection.channel()
    channel.queue_declare(queue=QUEUE_NAME, durable=True)
    for i in range(count):
        channel.basic_publish(exchange="", routing_key=QUEUE_NAME, body=f"task-{i}")
    connection.close()
    return jsonify(published=count, queue=QUEUE_NAME)


@app.get("/cpu")
def cpu():
    ms = min(int(request.args.get("ms", 200)), 5000)
    end = time.time() + ms / 1000
    while time.time() < end:
        pass
    return jsonify(burned_ms=ms, hostname=socket.gethostname())


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
