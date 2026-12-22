FROM python:3.12-slim

WORKDIR /app

# Install dependencies first so this layer is cached between builds
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py worker.py ./

EXPOSE 5000

# Runs as root on purpose: it needs access to the mounted /var/run/docker.sock.
# (In production you would add the user to the docker group instead.)
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "2", "app:app"]
