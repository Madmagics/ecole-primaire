// Service worker du jeu École Primaire (généré par tools/versionnage_web).
// Rôle unique : garder en mémoire les gros fichiers du jeu dont le nom contient
// une empreinte de contenu (ex. index-3fa9c1d2e4b5.wasm). Un nom = un contenu,
// donc un fichier déjà téléchargé n'est jamais retéléchargé. Tout le reste
// (index.html, version.json, pages captcha...) passe normalement par le réseau.
const CACHE = 'jeu-fichiers-v1';
const IMMUABLE = /\/index-[0-9a-f]{12}(\.pck|\.wasm|\.js|\.audio\.worklet\.js|\.audio\.position\.worklet\.js)$/;

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('fetch', (event) => {
	const req = event.request;
	if (req.method !== 'GET') return;
	const url = new URL(req.url);
	if (url.origin !== self.location.origin || !IMMUABLE.test(url.pathname)) return;
	event.respondWith(depuisCache(event, url.origin + url.pathname));
});

async function depuisCache(event, cle) {
	const cache = await caches.open(CACHE);
	const trouve = await cache.match(cle);
	if (trouve) return trouve;
	const reponse = await fetch(cle, { cache: 'no-cache' });
	if (reponse.ok && reponse.status === 200) {
		// On rend la réponse tout de suite (la barre de progression avance),
		// la copie en cache se termine en arrière-plan.
		event.waitUntil(cache.put(cle, reponse.clone()).catch(() => {}));
	}
	return reponse;
}
