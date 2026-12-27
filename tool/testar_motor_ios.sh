#!/bin/bash
# Roda o motor de rotas do iPhone (o mesmo binário e o mesmo OfflineActor.mm do
# app) num iPhone simulado, com o pacote de um estado e sem usar a internet
# para calcular. Uso: tool/testar_motor_ios.sh [UF]
set -euo pipefail
UF=${1:-SP}; B=https://motor.200-141-16-177.sslip.io/mapa/offline
W="$PWD/build/motor ios"; rm -rf "$W"; mkdir -p "$W/quadros"; R="$PWD"; cd "$W"
URL=$(sed -n "s/.*:http => \"\(.*\)\",.*/\1/p" "$R/ios/ValhallaWrapper.podspec" | sed 's/#{s.version}/0.6.6/')
curl -fsSL -o w.zip "$URL" & 
N=$(curl -fsSL $B/pacotes.json | python3 -c "import json,sys;print(json.load(sys.stdin)['ufs']['$UF']['rotas']['u'])")
curl -fsSL -o r.tar "$B/$N"; wait
unzip -q w.zip; tar -xf r.tar -C quadros; ls
python3 - "$W/quadros" "$R/assets/data/motor_offline.json" <<'PY'
import sys; open('motor.json','w').write(open(sys.argv[2],encoding='utf8').read().replace('@QUADROS@',sys.argv[1]))
PY
S=$(find . -maxdepth 3 -type d -path '*simulator*' -name '*.framework' | head -1); A=$(find . -path '*simulator*' -name '*.a' | head -1)
echo "framework=$S lib=$A"
cat > t.mm <<'M'
#import "OfflineActor.h"
int main(int c, char **v) { @autoreleasepool {
  OfflineActor *a = [[OfflineActor alloc] initWithConfigPath:@(v[1])];
  if (!a) { puts("FALHOU: motor nao abriu"); return 2; }
  int bad = 0;
  for (int i = 2; i < c; i++) {
    NSDate *t = NSDate.date; NSString *r = [a route:@(v[i])];
    NSDictionary *j = r ? [NSJSONSerialization JSONObjectWithData:[r dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    NSDictionary *s = j[@"trip"][@"summary"];
    if (!s) { bad++; printf("FALHOU: %s\n", r ? [r substringToIndex:MIN(300, r.length)].UTF8String : "sem resposta"); continue; }
    printf("OK %.1f km %.0f min | alternativas %lu | %.1f s\n", [s[@"length"] doubleValue], [s[@"time"] doubleValue]/60, (unsigned long)[j[@"alternates"] count], -t.timeIntervalSinceNow);
  }
  return bad; } }
M
if [ -n "$S" ]; then L=(-F "$(dirname "$S")" -framework "$(basename "$S" .framework)" -Wl,-rpath,"$W/$(dirname "$S")"); else L=("$A"); fi
xcrun --sdk iphonesimulator clang++ -arch arm64 -std=c++20 -fobjc-arc -mios-simulator-version-min=16.4 -I "$R/ios/Runner" t.mm "$R/ios/Runner/OfflineActor.mm" "${L[@]}" -framework Foundation -lz -lc++ -o t
D=$(xcrun simctl list devices available | grep -m1 iPhone | grep -oE '[0-9A-F-]{36}'); xcrun simctl boot "$D" || true
python3 - "$HOME/Library/Developer/CoreSimulator/Devices/$D/data/Library/tzdata" "$R/assets/data/fusos.json.gz" <<'PY'
import sys,os,json,gzip  # igual a OfflineRouteService.writeTimeZones
os.makedirs(sys.argv[1],exist_ok=True)
for k,v in json.load(gzip.open(sys.argv[2])).items(): open(f'{sys.argv[1]}/{k}','w',encoding='utf8').write(v)
PY
q() { echo "{\"locations\":[{\"lat\":$1,\"lon\":$2,\"type\":\"break\"},{\"lat\":$3,\"lon\":$4,\"type\":\"break\"}],\"costing\":\"auto\",\"costing_options\":{\"auto\":{\"use_distance\":0.1}},\"language\":\"pt-BR\",\"directions_options\":{\"units\":\"kilometers\"},\"alternates\":2}"; }
roda() { # nome, pasta dos quadros
  echo "== $1"; sed "s#\"tile_dir\":\"[^\"]*\"#\"tile_dir\":\"$2\"#" motor.json > m2.json
  xcrun simctl spawn "$D" "$W/t" "$W/m2.json" "${Q[@]}" || F=1; }
if [ "$UF" = SE ]; then Q=("$(q -10.9472 -37.0731 -10.6850 -37.4250)"); else
  Q=("$(q -21.1775 -47.8103 -22.0087 -47.8909)" "$(q -23.5505 -46.6333 -21.1775 -47.8103)"
     "$(q -21.18 -47.80 -21.20 -47.82)" "$(q -22.0087 -47.8909 -22.02 -47.90)" "$(q -23.5505 -46.6333 -23.56 -46.65)" "$(q -20.5386 -47.4008 -20.55 -47.41)"); fi
F=0
echo "$(find quadros -name '*.gph.gz' | wc -l) quadros de $(tar tf r.tar | wc -l)"; ls -la quadros/2/000/396/528.gph.gz 2>/dev/null || true
find quadros -name '*.gz' -print0 | xargs -0 -n 50 gzip -t && echo "arquivos inteiros"
roda "compactado, pasta com espaco" "$W/quadros"
if [ "$F" = 1 ] || [ "$UF" = SE ]; then
  T=/tmp/quadros_se; rm -rf $T $T-aberto; cp -R quadros $T; cp -R quadros $T-aberto; find $T-aberto -name '*.gz' -exec gunzip {} +
  roda "compactado, sem espaco" $T
  roda "aberto, sem espaco" $T-aberto
  mkdir -p "$W/aberto x"; cp -R $T-aberto/ "$W/aberto x/"
  roda "aberto, com espaco" "$W/aberto x"
fi
exit $F
