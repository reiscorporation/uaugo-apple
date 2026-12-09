# App Store Connect → Privacidade do app (respostas)

Conferido no código em 09/12/2026 (versão 1.2.73).

**O app coleta dados?** Sim. **Rastreamento (tracking)?** Não: não há publicidade, IDFA nem
cruzamento com dados de outras empresas (o app não pede "Permitir rastreamento").

| Tipo (nome na Apple) | Coletado | Vinculado à identidade | Rastreamento | Finalidade | De onde vem |
|---|---|---|---|---|---|
| Localização precisa | Sim | Sim | Não | Funcionalidade do app | Comboio, SOS, pedido de ajuda, alertas marcados |
| Localização aproximada | Sim | Sim | Não | Funcionalidade do app | Cidade base no clube |
| Nome | Sim | Sim | Não | Funcionalidade do app | Nome de piloto |
| Endereço de e-mail | Sim | Sim | Não | Funcionalidade do app | Login (Apple, Google ou e-mail) |
| Número de telefone | Sim | Sim | Não | Funcionalidade do app | Contato de emergência (opcional) |
| Fotos ou vídeos | Sim | Sim | Não | Funcionalidade do app | Foto do veículo (opcional) |
| Outro conteúdo do usuário | Sim | Sim | Não | Funcionalidade do app | Paradas, alertas, mensagens no clube/comboio |
| ID do usuário | Sim | Sim | Não | Funcionalidade do app | Conta do Firebase |
| ID do dispositivo | Sim | Sim | Não | Funcionalidade do app | Token de notificação |
| Interação com o produto | Sim | Não | Não | Análise | Firebase Analytics (eventos de uso, sem ID do usuário) |
| Dados de falhas | Sim | Não | Não | Funcionalidade do app | Firebase Crashlytics |
| Dados de diagnóstico | Sim | Não | Não | Funcionalidade do app | Firebase Crashlytics |

**NÃO marcar:**
- Áudio / gravações de voz: os comandos "UauGo…" são reconhecidos no próprio iPhone
  (requiresOnDeviceRecognition). A frase do destino usa o reconhecimento de fala da própria Apple;
  o UauGo não guarda nem envia o áudio.
- Contatos: o contato de emergência é digitado pela pessoa (o app não lê a agenda).
- Histórico de navegação/pesquisa: o histórico das viagens fica só no celular.
- Dados financeiros, saúde, dados sensíveis: não há.

**Exclusão de conta:** Configurações → Privacidade e autorizações → Excluir todos os meus dados
(exigência 5.1.1(v) atendida). Página web: https://helpaitechcomboio.web.app/excluir-dados
