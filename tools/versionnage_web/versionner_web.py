#!/usr/bin/env python3
"""Versionnage de l'export Web Godot (lancé par GitHub Actions après l'export).

Ce que fait ce script, dans le dossier d'export Web :
1. Calcule une empreinte (hash) du moteur (index.js/.wasm/worklets) et du contenu
   du jeu (index.pck), puis renomme ces fichiers avec cette empreinte :
   index.wasm -> index-<moteur>.wasm, index.pck -> index-<contenu>.pck, etc.
   Un fichier dont le contenu n'a pas changé garde donc le même nom d'une mise
   à jour à l'autre, et le navigateur n'a pas besoin de le retélécharger.
2. Écrit version.json (noms + tailles de la version en ligne).
3. Modifie index.html : au lancement, la page lit version.json SANS cache, puis
   charge les bons fichiers. Une page index.html restée en cache charge donc
   quand même la dernière version.
4. Copie sw.js (service worker) qui garde les fichiers à empreinte en mémoire.
5. Affiche un bandeau « nouvelle version » si un onglet resté ouvert revient
   au premier plan après une mise à jour.

Le script s'arrête en erreur (et donc le déploiement aussi) si l'export Godot
ne ressemble plus à ce qu'il attend, plutôt que de publier un site cassé.
Usage : python3 versionner_web.py <dossier_export_web>
"""
import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

ICI = Path(__file__).resolve().parent
LONGUEUR_EMPREINTE = 12  # doit correspondre à IMMUABLE dans sw.js

# Fichiers du moteur : ils ne changent qu'avec la version de Godot.
# (suffixe ajouté au nom de base, obligatoire ?)
FICHIERS_MOTEUR = [
	(".js", True),
	(".wasm", True),
	(".audio.worklet.js", False),
	(".audio.position.worklet.js", False),
]


def erreur(msg: str) -> None:
	print(f"ERREUR versionnage web : {msg}", file=sys.stderr)
	sys.exit(1)


def empreinte(chemins: list[Path]) -> str:
	h = hashlib.sha256()
	for chemin in chemins:
		h.update(chemin.name.encode())
		with chemin.open("rb") as f:
			for bloc in iter(lambda: f.read(1 << 20), b""):
				h.update(bloc)
	return h.hexdigest()[:LONGUEUR_EMPREINTE]


LOADER_JS = r"""
<script>
/* Chargeur versionné (ajouté par tools/versionnage_web/versionner_web.py). */
(function () {
	var CETTE_VERSION = __BUILD__;
	var demarre = false;

	function lireVersion() {
		return fetch('version.json?t=' + Date.now(), { cache: 'no-store' }).then(function (r) {
			if (!r.ok) { throw new Error('version.json ' + r.status); }
			return r.json();
		});
	}

	function preparerServiceWorker() {
		if (!('serviceWorker' in navigator)) { return Promise.resolve(); }
		return navigator.serviceWorker.register('sw.js').then(function () {
			if (navigator.serviceWorker.controller) { return; }
			// Première visite : on laisse au service worker le temps de prendre
			// la main (3 s max) pour que les fichiers soient gardés dès maintenant.
			return new Promise(function (ok) {
				navigator.serviceWorker.addEventListener('controllerchange', ok);
				setTimeout(ok, 3000);
			});
		}).catch(function () {});
	}

	function nettoyerAnciennesVersions(v) {
		if (!('caches' in window)) { return; }
		var garder = [v.mainPack];
		['.js', '.wasm', '.audio.worklet.js', '.audio.position.worklet.js'].forEach(function (s) {
			garder.push(v.executable + s);
		});
		caches.open('jeu-fichiers-v1').then(function (cache) {
			return cache.keys().then(function (requetes) {
				requetes.forEach(function (req) {
					var nom = new URL(req.url).pathname.split('/').pop();
					if (garder.indexOf(nom) === -1) { cache.delete(req); }
				});
			});
		}).catch(function () {});
	}

	function demarrer(v) {
		if (demarre) { return; }
		demarre = true;
		window.__JEU_VERSION__ = v;
		var moteur = document.createElement('script');
		moteur.src = v.executable + '.js';
		moteur.onload = function () {
			var boot = document.createElement('script');
			boot.textContent = document.getElementById('godot-boot').textContent;
			document.body.appendChild(boot);
			nettoyerAnciennesVersions(v);
		};
		moteur.onerror = function () {
			// Fichier introuvable (déploiement en cours ?) : on retente une fois.
			if (!/retry=1/.test(location.search)) {
				location.replace(location.pathname + '?retry=1');
			}
		};
		document.body.appendChild(moteur);
	}

	function afficherBandeauMiseAJour() {
		if (document.getElementById('maj-bandeau')) { return; }
		var b = document.createElement('div');
		b.id = 'maj-bandeau';
		b.style.cssText = 'position:fixed;top:0;left:0;right:0;z-index:99998;display:flex;' +
			'align-items:center;justify-content:center;gap:12px;padding:10px;flex-wrap:wrap;' +
			'background:#FFF0D6;border-bottom:3px solid #7A4A2B;color:#4A2C17;' +
			'font:bold 16px system-ui,-apple-system,Segoe UI,Roboto,sans-serif';
		b.innerHTML = '<span>Une nouvelle version du jeu est disponible.</span>' +
			'<button style="padding:8px 16px;border-radius:12px;border:3px solid #7A4A2B;' +
			'background:#FFDD57;color:#4A2C17;font:inherit;cursor:pointer">Mettre à jour</button>';
		b.querySelector('button').addEventListener('click', function () {
			location.replace(location.pathname + '?v=' + Date.now());
		});
		document.body.appendChild(b);
	}

	// Onglet resté ouvert (iPad, mobile...) qui revient au premier plan :
	// on vérifie s'il y a eu une mise à jour entre-temps.
	document.addEventListener('visibilitychange', function () {
		if (document.visibilityState !== 'visible' || !demarre) { return; }
		lireVersion().then(function (v) {
			if (v.version !== window.__JEU_VERSION__.version) { afficherBandeauMiseAJour(); }
		}).catch(function () {});
	});

	Promise.all([
		lireVersion().catch(function () { return CETTE_VERSION; }),
		preparerServiceWorker(),
	]).then(function (r) { demarrer(r[0]); });
}());
</script>
"""


def main() -> None:
	if len(sys.argv) != 2:
		erreur("usage : versionner_web.py <dossier_export_web>")
	dossier = Path(sys.argv[1])
	html_path = dossier / "index.html"
	if not html_path.is_file():
		erreur(f"{html_path} introuvable")

	html = html_path.read_text(encoding="utf-8")

	# --- Repérage de la config Godot dans index.html ---
	m_cfg = re.search(r"const GODOT_CONFIG = (\{.*?\});\n", html)
	if not m_cfg:
		erreur("GODOT_CONFIG introuvable dans index.html (format d'export Godot changé ?)")
	config = json.loads(m_cfg.group(1))
	base = config.get("executable")
	if not base:
		erreur("GODOT_CONFIG.executable absent")

	# --- Empreintes ---
	moteur = []
	for suffixe, obligatoire in FICHIERS_MOTEUR:
		p = dossier / f"{base}{suffixe}"
		if p.is_file():
			moteur.append((suffixe, p))
		elif obligatoire:
			erreur(f"{p.name} introuvable")
	pck = dossier / f"{base}.pck"
	if not pck.is_file():
		erreur(f"{pck.name} introuvable")

	h_moteur = empreinte([p for _, p in moteur])
	h_contenu = empreinte([pck])
	executable = f"{base}-{h_moteur}"
	main_pack = f"{base}-{h_contenu}.pck"

	# --- Renommage ---
	for suffixe, p in moteur:
		p.rename(dossier / f"{executable}{suffixe}")
	pck.rename(dossier / main_pack)

	tailles = {
		f"{executable}.wasm": (dossier / f"{executable}.wasm").stat().st_size,
		main_pack: (dossier / main_pack).stat().st_size,
	}
	version = {
		"version": f"{h_moteur}-{h_contenu}",
		"executable": executable,
		"mainPack": main_pack,
		"fileSizes": tailles,
	}
	(dossier / "version.json").write_text(json.dumps(version, indent=1), encoding="utf-8")

	# --- index.html ---
	config.update({"executable": executable, "mainPack": main_pack, "fileSizes": tailles})
	nouvelle_cfg = (
		"const GODOT_CONFIG = Object.assign(" + json.dumps(config, ensure_ascii=False) + ", {"
		"executable: window.__JEU_VERSION__.executable, "
		"mainPack: window.__JEU_VERSION__.mainPack, "
		"fileSizes: window.__JEU_VERSION__.fileSizes});\n"
	)
	html = html[: m_cfg.start()] + nouvelle_cfg + html[m_cfg.end():]

	balise = f'<script src="{base}.js"></script>'
	m_boot = re.search(re.escape(balise) + r"(\s*)<script>(.*?)</script>", html, re.S)
	if not m_boot or html.count(balise) != 1:
		erreur(f"balise {balise} + script de démarrage introuvables dans index.html")
	loader = LOADER_JS.replace("__BUILD__", json.dumps(version))
	remplacement = (
		'<script type="text/plain" id="godot-boot">' + m_boot.group(2) + "</script>" + loader
	)
	html = html[: m_boot.start()] + remplacement + html[m_boot.end():]
	html_path.write_text(html, encoding="utf-8")

	# --- Service worker ---
	shutil.copyfile(ICI / "sw.js", dossier / "sw.js")

	print(f"Versionnage web OK : moteur={executable} contenu={main_pack}")


if __name__ == "__main__":
	main()
