"""SimpleTimeService - Returns current timestamp and visitor IP as JSON."""

from fastapi import FastAPI, Request
from datetime import datetime, timezone

app = FastAPI(title="SimpleTimeService")


@app.get("/")
async def time_service(request: Request):
    # Prefer X-Forwarded-For (set by ALB/Envoy), fall back to client.host
    visitor_ip = request.headers.get("X-Forwarded-For", request.client.host)
    # X-Forwarded-For can contain multiple IPs; take the first (original client)
    if visitor_ip and "," in visitor_ip:
        visitor_ip = visitor_ip.split(",")[0].strip()

    return {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "ip": visitor_ip
    }


@app.get("/health")
async def health():
    return {"status": "healthy"}
