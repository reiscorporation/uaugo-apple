# Gera assets/data/estados.json: contorno simplificado (~200 m) dos 27 estados,
# usado pelo mapa offline (lib/logic/offline_coverage.dart).
# Entrada: JSON {UF: geometria SpatiaLite em base64} tirado da tabela admins
# (admin_level=4) do admins.sqlite do motor na VPS. Uso:
#   python scripts/gerar-estados.py ufs_raw.json assets/data/estados.json
import base64, json, struct, sys
from shapely.geometry import MultiPolygon, Polygon
from shapely import coverage_simplify, make_valid

def ler(b):
    assert b[0] == 0 and b[1] == 1 and b[38] == 0x7C
    tipo, n = struct.unpack_from('<II', b, 39)
    assert tipo == 6, tipo
    o, ps = 47, []
    for _ in range(n):
        assert b[o] == 0x69 and struct.unpack_from('<I', b, o + 1)[0] == 3
        nr = struct.unpack_from('<I', b, o + 5)[0]; o += 9; rs = []
        for _ in range(nr):
            np = struct.unpack_from('<I', b, o)[0]; o += 4
            v = struct.unpack_from('<%dd' % (2 * np), b, o); o += 16 * np
            rs.append(list(zip(v[::2], v[1::2])))
        ps.append(Polygon(rs[0], rs[1:]))
    return MultiPolygon(ps)

raw = json.load(open(sys.argv[1]))
ufs = sorted(raw)
geo = [make_valid(ler(base64.b64decode(raw[u]))) for u in ufs]
geo = coverage_simplify(geo, 0.003)
out = {}
for u, g in zip(ufs, geo):
    ps = [p for p in getattr(g, 'geoms', [g]) if p.geom_type == 'Polygon']
    grande = max(p.area for p in ps)
    # O DF fica num "buraco" de GO: os aneis internos vao juntos (par/impar
    # nao vale entre aneis separados, entao o DF vem antes na ordem).
    out[u] = [[round(c, 4) for xy in p.exterior.coords[:-1] for c in xy]
              for p in ps if p.area > 1e-5 or p.area == grande]
ordem = ['DF'] + [u for u in ufs if u != 'DF']
json.dump({u: out[u] for u in ordem}, open(sys.argv[2], 'w'), separators=(',', ':'))
print({u: (len(out[u]), sum(map(len, out[u])) // 2) for u in ordem})
