window.APP_CONFIG = {
  roomId: "casa-alerta-vivo",
  publicBase: "http://127.0.0.1:8765",
  ntfyTopic: "casa-alerta-corebi-vivo",
  // Alertas gratis por email (ntfy)
  alertEmails: [
    "taveramartincho@gmail.com",
    "herediamariajose8@gmail.com"
  ],
  // WhatsApp (aviso local con wa.me; no hay SMS gratis fiable)
  alertWhatsApp: "543855053721",
  // Tras ACTIVAR: no alertar durante este margen (salir de la habitación)
  graceMs: 120000,
  detectEveryMs: 1200,
  personScore: 0.55,
  sirenSeconds: 8,
  cooldownMs: 45000
};
