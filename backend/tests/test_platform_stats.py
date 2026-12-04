import asyncio
import json

from domains.global_ops.api import router as ops


class FakeDb:
    def __init__(self):
        self.calls = 0

    async def fetchval(self, sql):
        self.calls += 1
        assert sql == "select public.public_platform_stats()"
        return json.dumps({"freelancers": 8, "vendors": 0, "approved_video_hours": 0})


class FakeResponse:
    def __init__(self):
        self.headers = {}


def test_platform_stats_reads_database_once_per_ttl():
    ops._stats_cache.update(at=0.0, data=None)
    db, resp = FakeDb(), FakeResponse()
    first = asyncio.run(ops.platform_stats(resp, None, db))
    second = asyncio.run(ops.platform_stats(FakeResponse(), None, db))
    assert first == second == {"freelancers": 8, "vendors": 0, "approved_video_hours": 0}
    assert db.calls == 1
    assert resp.headers["Cache-Control"] == f"public, max-age={ops.STATS_TTL_SECONDS}"


def test_platform_stats_route_is_public_get():
    paths = {(r.path, tuple(sorted(r.methods))) for r in ops.router.routes}
    assert ("/public/platform-stats", ("GET",)) in paths
