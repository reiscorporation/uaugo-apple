"""Baixa da Apple o perfil "UauGo App Store" atual e instala no Mac do
Codemagic, no lugar da cópia guardada no Codemagic (que fica velha quando
uma capacidade nova, como App Attest, é ligada no identificador).
"""
import base64
import glob
import os
import plistlib
import re
import time

import jwt
import requests

# 19/12: a conta 2 do Codemagic usa o perfil "UauGo App Store 2".
NOME = os.environ.get("PERFIL") or "UauGo App Store"
PASTA = os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles")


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


def plist_de(dados):
    ini, fim = dados.find(b"<?xml"), dados.find(b"</plist>")
    return plistlib.loads(dados[ini:fim + 8])


tok = jwt.encode(
    {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"],
     "iat": int(time.time()), "exp": int(time.time()) + 600,
     "aud": "appstoreconnect-v1"},
    chave(), algorithm="ES256",
    headers={"kid": os.environ["APP_STORE_CONNECT_KEY_IDENTIFIER"]})
API = "https://api.appstoreconnect.apple.com/v1/"
CAB = {"Authorization": "Bearer " + tok}
# 23/12: menu Compartilhar do iPhone (ios/Compartilhar) tem perfil próprio.
EXT_ID = "helpaitech.comboio.compartilhar"
EXT_NOME = NOME + " Compartilhar"


def pega(caminho, **params):
    r = requests.get(API + caminho, headers=CAB, params=params)
    r.raise_for_status()
    return r.json()["data"]


def cria(caminho, dados):
    r = requests.post(API + caminho, headers=CAB, json={"data": dados})
    if r.status_code >= 300:
        raise SystemExit(f"Apple recusou {caminho}: {r.status_code} {r.text[:400]}")
    return r.json()["data"]


def perfil_ativo(nome):
    return next((p for p in pega("profiles", **{"filter[name]": nome, "filter[profileState]": "ACTIVE"})
                 if p["attributes"]["name"] == nome), None)


def certificados(perfil):
    return {c["id"] for c in pega(f"profiles/{perfil['id']}/certificates")}


def perfil_extensao(principal):
    """Perfil do menu Compartilhar, com o mesmo certificado do app. Na 1ª vez
    cria o identificador e o perfil."""
    certs = certificados(principal)
    atual = perfil_ativo(EXT_NOME)
    if atual and certificados(atual) == certs:
        return atual
    ids = [b for b in pega("bundleIds", **{"filter[identifier]": EXT_ID})
           if b["attributes"]["identifier"] == EXT_ID]
    bid = ids[0] if ids else cria("bundleIds", {
        "type": "bundleIds",
        "attributes": {"identifier": EXT_ID, "name": "UauGo Compartilhar", "platform": "IOS"}})
    # Vencido, inválido ou de outro certificado: sai (só o deste nome).
    for p in pega("profiles", **{"filter[name]": EXT_NOME}):
        if p["attributes"]["name"] == EXT_NOME:
            requests.delete(API + "profiles/" + p["id"], headers=CAB).raise_for_status()
    return cria("profiles", {
        "type": "profiles",
        "attributes": {"name": EXT_NOME, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bid["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": c} for c in sorted(certs)]}}})


def instala(perfil, nome):
    dados = base64.b64decode(perfil["attributes"]["profileContent"])
    novo = plist_de(dados)
    print("Perfil:", novo["Name"], novo["UUID"], "vence", novo["ExpirationDate"])
    for f in glob.glob(os.path.join(PASTA, "*.mobileprovision")):
        try:
            if plist_de(open(f, "rb").read()).get("Name") == nome:
                os.remove(f)
                print("Removido perfil velho:", os.path.basename(f))
        except Exception:
            pass
    with open(os.path.join(PASTA, novo["UUID"] + ".mobileprovision"), "wb") as f:
        f.write(dados)
    return novo


os.makedirs(PASTA, exist_ok=True)
principal = perfil_ativo(NOME)
assert principal, "perfil não encontrado na Apple"
ent = instala(principal, NOME)["Entitlements"]
print("App Attest no perfil:",
      "com.apple.developer.devicecheck.appattest-environment" in ent)
instala(perfil_extensao(principal), EXT_NOME)
print("Instalado.")
