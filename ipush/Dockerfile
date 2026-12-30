FROM python:3.14-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY ipush.py .
ENV PYTHONUNBUFFERED=1
HEALTHCHECK --interval=60s --timeout=5s --start-period=20s CMD ["python", "-c", "import urllib.request as u; u.urlopen('http://localhost:8080/health', timeout=4)"]
# As the container's first process Python ignores Docker's usual stop signal, and gets killed 10 seconds later.
STOPSIGNAL SIGINT
CMD ["python", "ipush.py"]
