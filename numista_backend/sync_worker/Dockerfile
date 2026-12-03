FROM python:3.11-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py .
COPY gemini_spend_guard.py .

# Cloud Run Jobs execute the entrypoint and exit when done
ENTRYPOINT ["python", "main.py"]
