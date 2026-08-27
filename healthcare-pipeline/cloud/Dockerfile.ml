FROM python:3.11-slim

ENV PYTHONUNBUFFERED=1

WORKDIR /app

COPY requirements.ml.txt /app/requirements.ml.txt
RUN pip install --no-cache-dir -r /app/requirements.ml.txt

COPY ml_trainer.py /app/ml_trainer.py

CMD ["python", "/app/ml_trainer.py"]
