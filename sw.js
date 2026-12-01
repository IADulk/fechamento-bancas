// Service worker mínimo: permite instalar o app. Não guarda dados offline
// (tudo vem do Supabase), só repassa as requisições para a rede.
self.addEventListener('install', e => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', () => {});
