import asyncio
from contextlib import asynccontextmanager

import asyncpg
from fastapi import FastAPI, Response
from fastapi.middleware.cors import CORSMiddleware

from app.config import settings
from app.db import init_pools, close_pools
from app.routers import matcher, catalog

# Must stay under the Docker HEALTHCHECK --timeout (5s); both DBs are checked concurrently.
HEALTH_DB_TIMEOUT = 2.0

@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup: Initialize asyncpg connection pools
    await init_pools()
    yield
    # Shutdown: Close pools cleanly
    await close_pools()

app = FastAPI(
    title="Vinyl Record Catalog API",
    description="High-speed vinyl record matching and collection management API",
    version="1.0.0",
    lifespan=lifespan
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(matcher.router)
app.include_router(catalog.router)

@app.get("/")
async def root():
    return {
        "status": "online",
        "service": "Vinyl Record Catalog Backend",
        "version": "1.0.0"
    }

async def _check_db(dsn: str) -> str:
    # Open a fresh connection rather than borrowing from the pool: pooled
    # connections stay authenticated after a credential change, so only a new
    # login catches password/role drift before real requests start failing.
    try:
        conn = await asyncio.wait_for(asyncpg.connect(dsn), timeout=HEALTH_DB_TIMEOUT)
        try:
            await conn.fetchval("SELECT 1", timeout=HEALTH_DB_TIMEOUT)
        finally:
            await conn.close()
        return "ok"
    except Exception as e:
        return f"error: {type(e).__name__}"

@app.get("/health")
@app.get("/api/health")
async def health(response: Response):
    catalog, musicbrainz = await asyncio.gather(
        _check_db(settings.CATALOG_DB_URL),
        _check_db(settings.MUSICBRAINZ_DB_URL),
    )
    databases = {"catalog": catalog, "musicbrainz": musicbrainz}
    healthy = all(v == "ok" for v in databases.values())
    if not healthy:
        response.status_code = 503
    return {"status": "ok" if healthy else "degraded", "databases": databases}
