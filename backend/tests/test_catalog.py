from fastapi.testclient import TestClient

from app.main import app
from helpers import signup


def test_catalog():
    with TestClient(app) as c:
        assert c.get("/api/catalog/circuits").status_code == 401
        c.headers.update(signup(c, "cat@test.com"))
        circuits = c.get("/api/catalog/circuits").json()
        gp = [x for x in circuits if x["group"] == "motogp"]
        assert len(gp) == 22 and all(x["length_m"] and x["lat"] is not None for x in gp)
        assert any(x["name"] == "Autódromo de Tocancipá" for x in circuits if x["group"] == "colombia")
        assert all(x["url"].startswith("https://") for x in circuits)

        assert len(c.get("/api/catalog/brands").json()) > 50
        found = c.get("/api/catalog/bikes?brand=Yamaha&q=mt-07").json()
        assert any(b["id"] == "yamaha-mt-07" for b in found) and all(b["brand"] == "Yamaha" for b in found)
        mt = c.get("/api/catalog/bikes/yamaha-mt-07").json()
        assert "270°" in mt["specs"]["Motor"] and mt["url"]
        rp05 = c.get("/api/catalog/bikes?brand=Yamaha&q=rp05").json()
        assert rp05 and all(b["code"] == "RP05" and b["years"][0] < 2008 for b in rp05)
        co = c.get("/api/catalog/bikes?brand=AKT&region=CO&limit=6000").json()
        assert len(co) > 20 and all("CO" in b["regions"] for b in co)
        assert all(b["years"][1] >= 2026 for b in c.get("/api/catalog/bikes?brand=Kawasaki&recent=true").json())
        rm = next(b for b in c.get("/api/catalog/bikes?brand=Yamaha&q=mt-07&limit=6000").json() if b["code"] and b["specs_count"] > 5)
        assert c.get(f"/api/catalog/bikes/{rm['id']}").json()["specs"]["Motor"]
        assert c.get("/api/catalog/bikes/no-existe").status_code == 404

        b = c.post("/api/bikes", json={"brand": "Yamaha", "model": "MT-07", "catalog_id": "yamaha-mt-07"}).json()
        assert c.get(f"/api/bikes/{b['id']}").json()["catalog_id"] == "yamaha-mt-07"
