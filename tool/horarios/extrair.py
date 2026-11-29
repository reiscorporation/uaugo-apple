"""Horários de funcionamento do OpenStreetMap (ODbL), por estado.

Lê o brazil-latest.osm.pbf e grava horarios/<UF>.json.gz:
  { "v": data, "uf": "SP", "p": [[nome, lat*1e5, lng*1e5, "opening_hours"], ...] }
Só estabelecimentos com nome e horário (amenity/shop/tourism/leisure/...).
O UF sai do ponto pela grade de estados (aproximada pelos limites do OSM
carregados na 1ª passada: admin_level=4).
Uso: python -I extrair.py <pbf> <pasta_saida>
Depois: index.json (bbox por UF) e subir para gs://helpaitechcomboio.firebasestorage.app/public/horarios/
"""
import gzip
import json
import sys
import time

import osmium
import osmium.geom
from shapely import wkb as swkb
from shapely.strtree import STRtree
from shapely.geometry import Point

KEYS = ("amenity", "shop", "tourism", "leisure", "craft", "office", "healthcare")
UFS = {"AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS", "MT",
       "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"}

fab = osmium.geom.WKBFactory()


class States(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.geoms, self.ufs = [], []

    def area(self, a):
        t = a.tags
        if t.get("admin_level") != "4" or t.get("boundary") != "administrative":
            return
        uf = (t.get("ISO3166-2") or "").replace("BR-", "")
        if uf not in UFS:
            return
        try:
            g = swkb.loads(fab.create_multipolygon(a), hex=True)
        except Exception:
            return
        self.geoms.append(g)
        self.ufs.append(uf)


class Pois(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.out = []

    def _take(self, tags, lat, lng):
        h = tags.get("opening_hours")
        n = tags.get("name")
        if not h or not n or not any(k in tags for k in KEYS):
            return
        self.out.append([n.strip(), round(lat * 1e5), round(lng * 1e5), h.strip()[:200]])

    def node(self, n):
        if "opening_hours" in n.tags and n.location.valid():
            self._take(n.tags, n.location.lat, n.location.lon)

    def way(self, w):
        if "opening_hours" not in w.tags:
            return
        xs = [(nd.lat, nd.lon) for nd in w.nodes if nd.location.valid()]
        if xs:
            self._take(w.tags, sum(p[0] for p in xs) / len(xs), sum(p[1] for p in xs) / len(xs))


def main():
    pbf, outdir = sys.argv[1], sys.argv[2]
    t0 = time.time()
    st = States()
    st.apply_file(pbf, locations=True, idx="flex_mem")
    print("estados", len(st.ufs), round(time.time() - t0), "s", flush=True)
    tree = STRtree(st.geoms)
    po = Pois()
    po.apply_file(pbf, locations=True, idx="flex_mem")
    print("lugares com horário", len(po.out), round(time.time() - t0), "s", flush=True)
    by = {}
    for p in po.out:
        pt = Point(p[2] / 1e5, p[1] / 1e5)
        uf = None
        for i in tree.query(pt):
            if st.geoms[i].contains(pt):
                uf = st.ufs[i]
                break
        if uf:
            by.setdefault(uf, []).append(p)
    v = time.strftime("%Y-%m-%d")
    for uf, lst in sorted(by.items()):
        with gzip.open(f"{outdir}/{uf}.json.gz", "wt", encoding="utf-8") as f:
            json.dump({"v": v, "uf": uf, "p": lst}, f, ensure_ascii=False, separators=(",", ":"))
        print(uf, len(lst), flush=True)
    print("fim", round(time.time() - t0), "s")


if __name__ == "__main__":
    main()
