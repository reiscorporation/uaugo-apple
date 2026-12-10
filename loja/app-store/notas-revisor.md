# App Review → Notas para o revisor (colar em inglês)

Campos de contato (preencher com os seus dados): nome, sobrenome, telefone, e-mail.
Conta de demonstração: e-mail e senha de uma conta de TESTE criada por você (não a sua pessoal).

---

UauGo is a turn-by-turn navigation app for drivers and motorcycle riders in Brazil, with speed camera
warnings, community road alerts and group trips ("expeditions") where members see each other on the map.

HOW TO TEST
- Solo navigation needs no account: tap "Para onde?" (Where to?), choose a destination and tap "Iniciar".
  Turn-by-turn voice guidance starts. A route can also be simulated ("Simular a viagem") without driving.
- Group features (expeditions, alerts, clubs) need sign-in. Demo account: [EMAIL] / [PASSWORD]
  (Sign in with Apple and Google are also available).
- Expedition: with the demo account, under "Nova expedição" type a name and tap "Criar e planejar roteiro" to create a group trip with a route and stops. The 8-character invite code shown can be typed on a second device in "Entrar no comboio" to see both members on the map.
  expedition that already has a route and another member.

CARPLAY (com.apple.developer.carplay-maps)
- Connect to CarPlay (or the CarPlay simulator) and open UauGo. Use the search button to pick a
  destination or a saved place; the map shows the route, maneuvers, speed limit and alerts.
- Navigation keeps working with the iPhone locked, like other navigation apps.

LOCATION IN THE BACKGROUND (UIBackgroundModes: location)
- Used only while navigating, while connected to CarPlay, or inside an expedition when the user turns on
  "Compartilhar posição em segundo plano" (off by default). This keeps voice guidance, speed camera
  warnings and CarPlay working with the screen locked, and lets the group see where each member is.
  The iOS location indicator is visible, and updates stop when navigation ends or the user leaves the
  expedition.

AUDIO IN THE BACKGROUND (UIBackgroundModes: audio)
- Spoken turn-by-turn instructions and alert sounds while the screen is locked or CarPlay is in use.

MICROPHONE / SPEECH
- Used only after the user taps the alert or search (magnifier) button: the user speaks the alert
  ("oil on the road") or the place to search. With the optional "helmet intercom microphone" setting,
  that phrase is heard through the Bluetooth intercom. Audio is not stored by UauGo.
- Siri shortcuts: "Navegar com o UauGo", "Marcar radar no UauGo", "Quanto falta no UauGo".

ACCOUNT DELETION
- Configurações → Privacidade e autorizações → Excluir todos os meus dados.

USER CONTENT
- Vehicle photos, names and messages are visible only to members of private expeditions and clubs
  (joined by invitation code). Community road alerts do not show the author.
