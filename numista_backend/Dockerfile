# Use the official Python lightweight image.
# https://hub.docker.com/_/python
FROM python:3.11-slim

# Allow statements and log messages to immediately appear in the Knative logs
ENV PYTHONUNBUFFERED=True

# Copy local code to the container image.
ENV APP_HOME=/app
WORKDIR $APP_HOME
COPY . ./
COPY NumisMate_Collection_Template.xlsx .

# Install system dependencies for pillow-heif (HEIC→JPEG conversion) and opencv-python QR decode
RUN apt-get update && apt-get install -y --no-install-recommends libheif-dev libgl1 libglib2.0-0 libxcb1 libsm6 libxext6 libxrender1 && rm -rf /var/lib/apt/lists/*

# Upgrade pip first to ensure the latest resolver handles complex dependency trees correctly.
RUN pip install --upgrade pip

# Install production dependencies and prove OpenCV QRCodeDetector loads cleanly.
RUN pip install --no-cache-dir --upgrade-strategy eager -r requirements.txt \
    && python -c "import cv2; cv2.QRCodeDetector(); print('cv2_qr_ready', cv2.__version__)"

# Fallback identity for GET /api/version. Cloud Run deploy overrides this with
# --update-env-vars GIT_SHA=... (never --set-env-vars, which would wipe the service env).
ARG GIT_SHA=unknown
ENV GIT_SHA=${GIT_SHA}

# Run the web service on container startup using Uvicorn.
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080"]
