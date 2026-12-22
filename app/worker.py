"""
Queue consumer. Runs from the same image as the web app (different command).
In K8s, KEDA scales this Deployment by the number of messages waiting in RabbitMQ.
"""
import os
import socket
import time

import pika

RABBITMQ_URL = os.getenv("RABBITMQ_URL", "amqp://guest:guest@rabbitmq:5672/")
QUEUE_NAME = os.getenv("QUEUE_NAME", "tasks")
PROCESS_SECONDS = float(os.getenv("PROCESS_SECONDS", "1"))
HOST = socket.gethostname()


def handle(channel, method, _properties, body):
    print(f"[{HOST}] processing {body.decode()}", flush=True)
    time.sleep(PROCESS_SECONDS)  # pretend to do some work
    channel.basic_ack(delivery_tag=method.delivery_tag)


def main():
    while True:
        try:
            connection = pika.BlockingConnection(pika.URLParameters(RABBITMQ_URL))
            channel = connection.channel()
            channel.queue_declare(queue=QUEUE_NAME, durable=True)
            channel.basic_qos(prefetch_count=1)  # one message at a time per worker
            channel.basic_consume(queue=QUEUE_NAME, on_message_callback=handle)
            print(f"[{HOST}] waiting for messages on '{QUEUE_NAME}'", flush=True)
            channel.start_consuming()
        except pika.exceptions.AMQPConnectionError:
            print(f"[{HOST}] RabbitMQ not reachable, retrying in 5s", flush=True)
            time.sleep(5)


if __name__ == "__main__":
    main()
