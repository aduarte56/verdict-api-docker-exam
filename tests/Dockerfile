# syntax=docker/dockerfile:1
# Test container
# Does not run the application, but the tests. 
FROM python:3.12-slim

RUN pip install --no-cache-dir pytest==8.3.* requests==2.32.*

WORKDIR /tests
COPY tests/ ./

# API_URL provided by compose. Tests expect the API to be reachable.
ENTRYPOINT ["pytest", "-v"]