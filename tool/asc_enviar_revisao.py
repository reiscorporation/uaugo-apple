"""Envia a versão do iPhone para revisão da App Store (produção), sem precisar
entrar no site. Roda no Codemagic (workflow ios-loja), com a chave da
integração "UauGo ASC".

Variáveis: VERSAO (ex.: 1.2.92), NOVIDADES (texto do "O que há de novo").
Se outra versão estiver aguardando revisão, ela é retirada e substituída.
Lançamento automático após a aprovação.
"""
import base64
import os
import re
import sys
import time

import jwt
import requests

BUNDLE = "helpaitech.comboio"
API = "https://api.appstoreconnect.apple.com/v1"
VERSAO = os.environ["VERSAO"].strip()
NOVIDADES = os.environ.get("NOVIDADES", "").strip()


def chave():
    key = os.environ["APP_STORE_CONNECT_PRIVATE_KEY"].strip()
    if key.startswith("@file:"):
        key = open(os.path.expanduser(key[6:])).read()
    elif key.startswith("@env:"):
        key = os.environ[key[5:]]
    key = key.replace("\\n", "\n").strip()
    if "BEGIN" not in key:
        try:
            key = base64.b64decode(key).decode()
        except Exception:
            pass
    body = re.sub(r"\s+", "", re.sub(r"-----[A-Z ]+-----", "", key))
    return ("-----BEGIN PRIVATE KEY-----\n"
            + "\n".join(body[i:i + 64] for i in range(0, len(body), 64))
            + "\n-----END PRIVATE KEY-----\n")


TOKEN = jwt.encode(
    {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"],
     "iat": int(time.time()), "exp": int(time.time()) + 1200,
     "aud": "appstoreconnect-v1"},
    chave(), algorithm="ES256",
    headers={"kid": os.environ["APP_STORE_CONNECT_KEY_IDENTIFIER"]})
H = {"Authorization": "Bearer " + TOKEN}


def req(metodo, path, data=None, **params):
    r = requests.request(metodo, API + path, headers=H, params=params or None,
                         json={"data": data} if data is not None else None)
    print(metodo, path, r.status_code)
    if r.status_code >= 300:
        print(r.text[:1500])
        sys.exit(1)
    return r.json().get("data") if r.text else None


app = req("GET", "/apps", **{"filter[bundleId]": BUNDLE})[0]
APP = app["id"]
print("App:", app["attributes"]["name"], APP)

# 1. Compilação da versão pedida, já processada.
builds = req("GET", "/builds", **{"filter[app]": APP,
                                  "filter[preReleaseVersion.version]": VERSAO,
                                  "sort": "-uploadedDate", "limit": 5})
for b in builds:
    a = b["attributes"]
    print("Build", VERSAO, a["version"], a["processingState"], a.get("usesNonExemptEncryption"))
build = next((b for b in builds if b["attributes"]["processingState"] == "VALID"), None)
if build is None:
    print("ERRO: nenhuma compilação", VERSAO, "processada (VALID)")
    sys.exit(1)
if build["attributes"].get("usesNonExemptEncryption") is None:
    req("PATCH", f"/builds/{build['id']}", {"type": "builds", "id": build["id"],
        "attributes": {"usesNonExemptEncryption": False}})

# 2. Versões da loja: retira a que estiver em revisão e reaproveita a editável.
versoes = req("GET", f"/apps/{APP}/appStoreVersions",
              **{"filter[platform]": "IOS", "limit": 10})
for v in versoes:
    print("Versão", v["attributes"]["versionString"], v["attributes"]["appStoreState"])

for s in req("GET", "/reviewSubmissions", **{"filter[app]": APP, "filter[platform]": "IOS",
                                             "limit": 10}):
    st = s["attributes"]["state"]
    print("Envio para revisão", s["id"], st)
    if st in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"):
        req("PATCH", f"/reviewSubmissions/{s['id']}", {"type": "reviewSubmissions",
            "id": s["id"], "attributes": {"canceled": True}})
        print("Envio anterior retirado")

EDITAVEIS = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED",
             "METADATA_REJECTED", "INVALID_BINARY", "WAITING_FOR_REVIEW", "IN_REVIEW"}
versao = None
for _ in range(12):
    versoes = req("GET", f"/apps/{APP}/appStoreVersions",
                  **{"filter[platform]": "IOS", "limit": 10})
    pend = [v for v in versoes if v["attributes"]["appStoreState"] in EDITAVEIS]
    if not pend:
        break
    v = pend[0]
    if v["attributes"]["appStoreState"] in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
        print("Aguardando a retirada da versão", v["attributes"]["versionString"])
        time.sleep(10)
        continue
    versao = v
    break

attrs = {"versionString": VERSAO, "releaseType": "AFTER_APPROVAL"}
if versao is None:
    versao = req("POST", "/appStoreVersions", {"type": "appStoreVersions",
                 "attributes": {"platform": "IOS", **attrs},
                 "relationships": {"app": {"data": {"type": "apps", "id": APP}}}})
else:
    req("PATCH", f"/appStoreVersions/{versao['id']}", {"type": "appStoreVersions",
        "id": versao["id"], "attributes": attrs})
VID = versao["id"]
print("Versão da loja", VERSAO, VID)

req("PATCH", f"/appStoreVersions/{VID}/relationships/build",
    {"type": "builds", "id": build["id"]})

# 3. "O que há de novo".
if NOVIDADES:
    for loc in req("GET", f"/appStoreVersions/{VID}/appStoreVersionLocalizations"):
        print("Idioma", loc["attributes"]["locale"])
        req("PATCH", f"/appStoreVersionLocalizations/{loc['id']}",
            {"type": "appStoreVersionLocalizations", "id": loc["id"],
             "attributes": {"whatsNew": NOVIDADES}})

# 4. Envio para revisão.
abertos = [s for s in req("GET", "/reviewSubmissions", **{"filter[app]": APP,
           "filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW"})]
if abertos:
    sub = abertos[0]
else:
    sub = req("POST", "/reviewSubmissions", {"type": "reviewSubmissions",
              "attributes": {"platform": "IOS"},
              "relationships": {"app": {"data": {"type": "apps", "id": APP}}}})
itens = req("GET", f"/reviewSubmissions/{sub['id']}/items")
if not itens:
    req("POST", "/reviewSubmissionItems", {"type": "reviewSubmissionItems",
        "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": VID}}}})
req("PATCH", f"/reviewSubmissions/{sub['id']}", {"type": "reviewSubmissions",
    "id": sub["id"], "attributes": {"submitted": True}})
print("ENVIADA para revisão:", VERSAO, "build", build["attributes"]["version"])
