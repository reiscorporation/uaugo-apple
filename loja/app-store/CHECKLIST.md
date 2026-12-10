# UauGo iPhone → produção na App Store (checklist)

Preparado em 09/12/2026 para a 1.2.73 (ou a 1.2.74, ver item 1). Só enviar à revisão depois do OK do teste no carro.

## Já pronto (nesta pasta)
- [x] textos.md: nome, subtítulo, texto promocional, palavras-chave, descrição, novidades, categoria, URLs, classificação etária
- [x] privacidade.md: respostas do formulário "Privacidade do app" (conferidas no código)
- [x] notas-revisor.md: notas em inglês (CarPlay, localização e áudio em segundo plano, voz, exclusão de conta)
- [x] gerar-telas.py: monta as capturas 1290×2796 com logo e legenda (previa-layout.png mostra o modelo)
- [x] Links no ar: privacidade, exclusão de dados e uaugo.com.br (respondem 200)
- [x] No app: Entrar com a Apple, excluir conta pelo app, só iPhone, ITSAppUsesNonExemptEncryption = NO (sem pergunta de criptografia)
- [x] Textos das autorizações do iPhone reescritos (localização citava só o comboio; câmera/fotos só "moto")

## Preenchido no App Store Connect em 09/12 (Claude)
- Versão 1.2.77 com a compilação 13; descrição, texto promocional, palavras-chave, URLs, copyright, notas do revisor
- Subtítulo, categorias Navegação/Viagens, classificação etária (4+)
- Privacidade: links + 12 tipos de dados configurados (falta o Ricardo clicar Publicar, que é uma declaração)
- Preço gratuito, só Brasil; Mac e Vision Pro desligados

## 1. Versão a enviar
Os textos das autorizações foram corrigidos depois da 1.2.73. Se o teste da 1.2.73 for bom, gerar a
**1.2.74**, com o mesmo código mais os textos novos, e enviar essa. O texto vago de localização é motivo
comum de recusa (5.1.1).

## 2. Com você (dados e decisões suas)
- [ ] Contato da revisão: nome, sobrenome, telefone, e-mail (também libera os testadores externos)
- [ ] E-mail de feedback do TestFlight
- [ ] Conta de demonstração para o revisor (crie uma conta de teste; eu não crio contas nem digito senhas)
- [ ] Com essa conta, uma expedição de demonstração com rota e me passar o código, para as notas
- [ ] Capturas do iPhone (lateral + volume), salvas em loja/app-store/capturas/ como 01…06:
      01 navegando com uma manobra · 02 comboio com o grupo no mapa · 03 faixa de alerta ·
      04 navegação 3D · 05 tela "Na rota" · 06 tela inicial com Casa/Trabalho
- [ ] Aprovar a prévia das capturas e dos textos
- [ ] Aceitar termos/acordos pendentes no App Store Connect, se houver
- [ ] Decidir: lançar automático ao aprovar ou manual
- [ ] Botão final "Enviar para revisão"

## 3. Riscos conhecidos (não impedem a revisão da Apple)
- A busca de lugares ainda usa o Google Places, exibida no mapa próprio (OSM). Os termos do Google não
  permitem mostrar conteúdo do Places em mapa que não seja do Google, e pedem o "Powered by Google". O
  risco é o Google suspender a chave, não a Apple recusar. Ver memória "uaugo-termos-google".
- Conteúdo de usuários (diretriz 1.2): se o revisor pedir, incluir "Denunciar" e "Bloquear usuário"
  nas fotos e mensagens.
