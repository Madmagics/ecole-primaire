## Sauvegarde/charge l'etat qui doit survivre a un REDEMARRAGE du jeu. Gere PLUSIEURS comptes
## locaux (2026-08-01, retour utilisateur : le jeu doit pouvoir etre partage par plusieurs enfants
## sur le meme appareil, chacun avec son propre pseudo/mot de passe) au lieu d'un profil unique :
## chaque compte a son propre profil (nom/prenom/classe/date de naissance/pays) et sa propre
## progression (economie, cartes, stats). Plein ecran reste partage au niveau de l'appareil, PAS
## par compte. Le volume (musique/bruitages) EST par compte depuis le 2026-09-05 (voir
## DEFAULT_VOLUME plus bas) : chaque compte a son propre reglage, et l'ecran d'accueil (personne
## connecte) revient toujours a 50/50, jamais au reglage du dernier compte utilise.
##
## Theme d'interface PAR COMPTE depuis le 2026-09-06 (retour utilisateur : "pour l ecran dintro je
## veux que le theme de couleur soit fixe et ne varie pas de 'fete foraine', des le log in dans un
## compte, le theme du compte prend effet") - remplace l'ancien fonctionnement "partage au niveau
## de l'appareil" decrit ci-dessus (device_settings["ui_theme"] n'est plus ecrit ni relu, une
## ancienne sauvegarde qui le contient encore le voit simplement ignore, meme principe que
## "custom_bindings"/"master_volume" plus bas). Meme mecanique que le volume : ui_theme reflete
## toujours la valeur COURANTE (DEFAULT_UI_THEME "fete_foraine" sur l'ecran d'accueil, ou le theme
## choisi par le compte connecte), stocke dans profile["ui_theme"], voir
## _apply_theme_from_profile()/_reset_theme_to_default() plus bas.
##
## Systeme de reassignation clavier retire (2026-09-02, retour utilisateur : "on supprime tous
## les raccourcis clavier, je veux un jeu qui se joue uniquement a la souris ou au tactile") :
## REBINDABLE_ACTIONS/custom_bindings/_default_bindings/rebind_action()/get_binding_label()/etc.
## (et la cle "custom_bindings" de device_settings dans savegame.json) sont retires - le jeu n'a
## plus aucune touche a reassigner (voir la suppression de la section "Commandes" du menu,
## SectionControls). Une ancienne sauvegarde contenant encore "custom_bindings" n'en souffre pas :
## la cle est simplement ignoree au chargement (settings.get() sans elle).
##
## Personne n'est connecte au demarrage (voir current_account_id vide dans _ready()), meme si des
## comptes existent deja sur le disque : WelcomePanel (voir levels/park/park.tscn) demande
## systematiquement pseudo + mot de passe, ou la creation d'un nouveau compte - pas de liste des
## comptes existants affichee (retour utilisateur : on tape son pseudo, on ne le choisit pas dans
## une liste).
##
## Le mot de passe n'est jamais stocke en clair : sha256(sel + mot de passe), sel aleatoire genere
## via Crypto.generate_random_bytes(). Suffisant pour un jeu 100% local destine a des enfants,
## mais ce n'est PAS un hachage "lent" (bcrypt/argon2, absents de Godot) - a garder en tete si ce
## systeme est un jour expose en ligne (voir memoire projet sur la localisation internationale).
extends Node

const SAVE_PATH := "user://savegame.json"
const SALT_BYTE_LENGTH := 16
const MIN_PASSWORD_LENGTH := 4

## Longueur (en octets, voir _generate_random_hex) de l'id genere pour chaque evenement pousse au
## serveur (voir log_event() plus bas) - identique a SALT_BYTE_LENGTH par simplicite, pas de lien
## particulier entre les deux, juste "assez long pour ne jamais entrer en collision".
const EVENT_ID_BYTE_LENGTH := 16
## Intervalle (secondes) entre deux tentatives automatiques de pousser les evenements en attente
## (voir _setup_sync_retry_timer()) - filet de secours pour le cas ou le reseau revient APRES le
## dernier evenement/la derniere connexion (log_event()/login() tentent deja une synchro
## immediate a chaque appel, ce timer ne fait que rattraper les cas ou aucun des deux ne s'est
## reproduit depuis la coupure). Pas trop court : chaque tentative est une requete HTTP, inutile
## de la refaire toutes les secondes tant que rien de nouveau n'attend d'etre envoye (voir la garde
## "pending.is_empty()" dans _flush_pending_events()).
const SYNC_RETRY_INTERVAL_SECONDS := 30.0

## Volume (musique ET bruitages) applique sur l'ecran d'accueil (personne connecte) et pour tout
## compte qui n'a pas encore choisi son propre reglage (2026-09-05, retour utilisateur : "pour
## l'ecran d'arrivee, jaimerai que le son et la musique soient regle de base a 50%, chaque compte
## reglera son volume son et musique mais au retour sur la page intro on aura retour a 50/50") -
## voir _apply_volume_from_profile()/_reset_volume_to_default() plus bas.
const DEFAULT_VOLUME := 0.5

## Numero de version du format ecrit dans savegame.json (cle "version") - permet de distinguer
## une vraie migration de structure future (renommage de cle, changement de type...) du simple
## ajout/retrait de cle deja gere par les .get() avec valeur par defaut partout dans ce fichier.
## A incrementer et a traiter explicitement dans _read_from_path() le jour ou une migration reelle
## est necessaire ; pour l'instant la valeur est juste lue et ignoree (aucune migration a faire).
const SAVE_FORMAT_VERSION := 1

## Themes d'interface disponibles (voir CHARTE_GRAPHIQUE.md) : un identifiant stable (sauvegarde
## dans savegame.json, ne jamais renommer une cle existante) vers la Theme resource correspondante.
## preload() plutot que load() a l'usage : ce sont 4 fichiers fixes, connus a l'avance.
const THEMES := {
	"fete_foraine": preload("res://ui/theme/game_theme.tres"),
	"bonbon": preload("res://ui/theme/theme_bonbon.tres"),
	"tropical": preload("res://ui/theme/theme_tropical.tres"),
	"sombre": preload("res://ui/theme/theme_sombre.tres"),
}
const DEFAULT_UI_THEME := "fete_foraine"

## Apercu compact (libelle + couleurs) pour les vignettes de selection de SectionConfig - tenu a
## jour a la main en cohérence avec la palette de chaque .tres (voir CHARTE_GRAPHIQUE.md). Pas de
## lecture dynamique du Theme resource pour rester simple (3 couleurs suffisent a une vignette).
const THEME_PREVIEWS := {
	"fete_foraine": {"label": "Fête foraine", "bg": Color("FFF0D6"), "border": Color("7A4A2B"), "accent": Color("FFDD57")},
	"bonbon": {"label": "Bonbon", "bg": Color("FFF3F8"), "border": Color("7A3B63"), "accent": Color("FF9BC8")},
	"tropical": {"label": "Aventure tropicale", "bg": Color("EAFBF6"), "border": Color("0E5C52"), "accent": Color("4FD8B0")},
	"sombre": {"label": "Sombre", "bg": Color("2B2E33"), "border": Color("B08D57"), "accent": Color("D9A63C")},
}

## Emis quand une connexion (login()) ou une creation de compte (create_account()) reussit.
signal account_logged_in(profile: Dictionary)
## Emis a la deconnexion (logout()) ou a la suppression du compte connecte (delete_current_account()).
signal account_logged_out
## Emis par _disconnect_due_to_server_failure() ci-dessous (2026-09-17, directive utilisateur
## explicite : "il ne peut pas y avoir d'etat hors ligne [...] si la connexion internet est rompue
## lors d'un update on ajoute un message deconnexion du serveur et le jeu revient sur la page
## d'intro en deconnectant le compte") - TOUJOURS emis juste apres account_logged_out (jamais seul,
## voir _disconnect_due_to_server_failure()) : WelcomePanel ecoute deja account_logged_out pour
## revenir sur l'ecran d'accueil (voir _on_account_logged_out()) - ce signal ne fait qu'AJOUTER le
## message d'erreur par-dessus ce retour deja en place, voir _on_server_connection_lost().
## [message] est deja le texte pret a afficher tel quel (pas de code d'erreur a traduire cote UI).
signal server_connection_lost(message: String)
## Emis quand le parent enregistre de nouvelles limites (set_all_grade_limits) : le badge des
## classes limitees se met a jour sans attendre la prochaine partie.
signal parental_limits_changed

## Reglages geres directement ici. fullscreen reste partage par tous les comptes de l'appareil (pas
## assez de logique propre a chacun pour justifier un autoload dedie, contrairement a Economy/
## CardCollection/ChallengeTracker, qui ont une vraie logique metier). ui_theme etait dans le meme
## cas jusqu'au 2026-09-06 (voir le commentaire de classe) - c'est desormais un reglage PAR COMPTE,
## comme le volume juste en dessous.
##
## Volume musique/bruitages separes (2026-09-04, retour utilisateur : deux barres au lieu d'un
## volume general unique) - chaque valeur pilote le bus AudioServer du meme nom (voir
## default_bus_layout.tres et SoundManager, qui assigne ses AudioStreamPlayer a ces bus).
## PAR COMPTE depuis le 2026-09-05 (retour utilisateur, voir DEFAULT_VOLUME ci-dessus) : ces 2
## variables refletent le volume COURANT (celui de l'ecran d'accueil tant que personne n'est
## connecte, sinon celui du compte connecte) - stockees dans profile["music_volume"]/
## profile["sfx_volume"] (comme les limites du controle parental, voir get_grade_limits()), PAS dans
## device_settings sur le disque (voir _save_to_disk()/_read_from_path()) : ce n'est plus un
## reglage unique de l'appareil.
var music_volume: float = DEFAULT_VOLUME # 0.0 (muet) a 1.0 (max)
var sfx_volume: float = DEFAULT_VOLUME # 0.0 (muet) a 1.0 (max)
var fullscreen: bool = false
var ui_theme: String = DEFAULT_UI_THEME

## Chaque compte est un Dictionary : {id, login, password_hash, password_salt, profile
## (nom/prenom/classe/date_naissance/pays), economy, cards, stats, grade_unlock}. Pas de classe
## dediee (Resource ou autre) : coherent avec le reste du projet, qui serialise deja Economy/
## CardCollection/etc. en Dictionary bruts plutot qu'en objets typés (voir leurs serialize()).
var _accounts: Array[Dictionary] = []

## Id du compte actuellement connecte, ou "" si personne n'est connecte (WelcomePanel visible).
var current_account_id: String = ""

## Motif du dernier echec de login() (2026-09-13, chantier "conflit de connexion") - vide au debut
## de chaque appel a login() (voir son tout premier statement), rempli sur un refus explicite que
## WelcomePanel doit afficher differemment du "Pseudo ou mot de passe incorrect" generique
## (volontairement indistinct pour tout le reste, voir login()) :
## - "compte_deja_connecte" n'existe plus depuis le 2026-09-20 (fn_login evince desormais toujours
##   la session precedente au lieu de refuser la nouvelle connexion, voir schema.sql et
##   _send_session_heartbeat() plus bas) - valeur retiree, ne peut plus etre affectee.
## - "connexion_requise" (2026-09-17, chantier "premiere connexion online obligatoire" - directive
##   utilisateur explicite : "il faut la premiere connexion online pour jouer [...] on reste sur un
##   navigateur web donc pas de chargement = pas d'internet = pas de jeu") : impossible de confirmer
##   les identifiants aupres du serveur (reseau coupe, VPS injoignable, ou connexion perdue en cours
##   de handshake) - login()/_login_from_server()/_resync_password_from_server() bloquent desormais
##   TOUS la connexion dans ce cas (plus de repli "confiance locale") : le joueur n'a rien fait de
##   mal, inutile de lui laisser croire a un mauvais mot de passe.
var last_login_error: String = ""

func _ready() -> void:
	_read_from_disk()
	## Toujours deconnecte au demarrage, meme si des comptes existent sur le disque - voir
	## commentaire de classe : WelcomePanel redemande systematiquement pseudo + mot de passe.
	current_account_id = ""
	## Sauvegarde automatique le temps du dev (2026-08-30, retour utilisateur : "la sauvegarde ne
	## fonctionne plus, a chaque connexion je dois tout recommencer") : voir WelcomePanel.ENABLED,
	## desactive depuis le 2026-08-26 pour sauter l'ecran de connexion pendant le developpement.
	## Sans connexion, current_account_id reste vide et save_current_account() ne fait jamais rien
	## (voir sa garde) - la progression vivait donc seulement en memoire et se perdait a chaque
	## relancement. En connectant automatiquement un compte "dev" local ici, la sauvegarde/
	## le chargement disque refonctionnent sans reafficher l'ecran de connexion. A retirer (ou
	## desactiver via DEV_AUTO_LOGIN) quand WelcomePanel.ENABLED repasse a true.
	if DEV_AUTO_LOGIN:
		_auto_login_dev_account()
	_apply_settings()
	## Voir le commentaire de _on_pack_completed_for_daily_limit() plus bas (application de la
	## limite quotidienne, 2026-09-06).
	EventBus.pack_completed.connect(_on_pack_completed_for_daily_limit)
	## Voir le commentaire de _setup_sync_retry_timer() plus bas (chantier "sauvegarde serveur",
	## 2026-09-13).
	_setup_sync_retry_timer()

## Voir le commentaire au point d'appel dans _ready(). Login silencieux (aucune UI a ce stade) sur
## un compte local fixe, cree au tout premier lancement puis simplement reutilise ensuite - permet
## a save_current_account()/reload_current_account() de fonctionner normalement tant que
## WelcomePanel.ENABLED est a false.
##
## Repasse a false le 2026-09-04 (retour utilisateur : ecran d'introduction plein ecran avec menu
## "Entrer en classe"/"Quitter" - voir WelcomePanel.ENABLED, repasse a true le meme jour) : comme
## prevu par le commentaire ci-dessus, ce contournement de dev n'a plus lieu d'etre des que l'ecran
## de connexion redevient actif. Repasser a true redonnerait un compte "dev" connecte
## automatiquement au demarrage, masquant a nouveau l'ecran d'introduction (voir la garde
## "current_account_id.is_empty()" dans WelcomePanel._ready()).
const DEV_AUTO_LOGIN := false
const DEV_ACCOUNT_LOGIN := "dev"
const DEV_ACCOUNT_PASSWORD := "devdev"

func _auto_login_dev_account() -> void:
	if await login(DEV_ACCOUNT_LOGIN, DEV_ACCOUNT_PASSWORD):
		return
	create_account(DEV_ACCOUNT_LOGIN, DEV_ACCOUNT_PASSWORD, {
		"nom": "Dev",
		"prenom": "Dev",
		"classe": GradeLevel.Grade.CP,
		"date_naissance": {"year": 2018, "month": 1, "day": 1},
		"pays": "fr",
	})

func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)

## --- Comptes ---

func _find_account_index_by_login(login_name: String) -> int:
	var normalized := login_name.strip_edges().to_lower()
	for i in _accounts.size():
		if String(_accounts[i].get("login", "")).to_lower() == normalized:
			return i
	return -1

func is_login_taken(login_name: String) -> bool:
	return _find_account_index_by_login(login_name) != -1

## Propose une variante DISPONIBLE de [base_login] quand il est deja pris (2026-09-13, voir point 5
## de project_auth_creation_comptes.md en memoire projet) - evite que l enfant doive lui-meme
## inventer une variante de plus en plus compliquee a la creation de compte. Ajoute un nombre a 2
## chiffres tire au hasard, retente jusqu a MAX_SUGGESTION_ATTEMPTS fois en cas de nouvelle
## collision (tres improbable en pratique, 90 valeurs possibles a 2 chiffres), puis se rabat sur un
## suffixe a 4 chiffres pour garantir un resultat meme dans un cas degenere.
const MAX_SUGGESTION_ATTEMPTS := 20

func suggest_login_variant(base_login: String) -> String:
	var trimmed := base_login.strip_edges()
	for _attempt in MAX_SUGGESTION_ATTEMPTS:
		var candidate := "%s%d" % [trimmed, randi_range(10, 99)]
		if not is_login_taken(candidate):
			return candidate
	return "%s%d" % [trimmed, randi_range(1000, 9999)]

func _hash_password(password: String, salt: String) -> String:
	return (salt + password).sha256_text()

func _generate_random_hex(byte_length: int) -> String:
	return Crypto.new().generate_random_bytes(byte_length).hex_encode()

## Tente une connexion. Renvoie true et connecte le compte si le pseudo existe et le mot de passe
## correspond, false sinon - pas de distinction entre "pseudo inconnu" et "mauvais mot de passe"
## dans le retour, pour ne pas laisser deviner quels pseudos existent deja (voir last_login_error
## pour la SEULE exception a cette regle). Devenue asynchrone le 2026-09-13 (2 chantiers, voir
## project_save_sync_architecture.md en memoire projet) :
## 1. "connexion cross-device" : un pseudo INCONNU de cet appareil (nouvel appareil/navigateur, ou
##    compte cree par une maitresse pour un enfant qui se connecte ensuite d'ailleurs) declenche une
##    tentative de recuperation aupres du serveur avant d'echouer, voir _login_from_server() plus
##    bas.
## 2. "conflit de connexion" : meme pour un pseudo DEJA connu de cet appareil, une reclamation de
##    session serveur est tentee (voir plus bas) - UNIQUEMENT pour verifier qu'aucun AUTRE appareil
##    ne joue deja sur ce compte en ce moment (voir fn_login dans schema.sql), jamais pour re-
##    verifier le mot de passe (deja fait juste avant, en local).
## MODIFIE le 2026-09-17 (chantier "premiere connexion online obligatoire", directive utilisateur
## explicite : "il faut la premiere connexion online pour jouer [...] on reste sur un navigateur web
## donc pas de chargement = pas d'internet = pas de jeu") : un probleme reseau/VPS injoignable ici
## NE bloquait PAS la connexion jusqu'ici (le jeu devait rester jouable hors-ligne) - il BLOQUE
## desormais la connexion comme n'importe quel autre refus (voir last_login_error ==
## "connexion_requise" plus bas) : le jeu ne se joue de toute facon jamais hors d'un navigateur
## connecte a internet, inutile de continuer en confiance locale le temps d'une coupure.
func login(login_name: String, password: String) -> bool:
	last_login_error = ""
	var index := _find_account_index_by_login(login_name)
	if index == -1:
		return await _login_from_server(login_name, password)
	var account: Dictionary = _accounts[index]
	var expected_hash: String = account.get("password_hash", "")
	var actual_hash := _hash_password(password, String(account.get("password_salt", "")))
	if expected_hash != actual_hash:
		## Mot de passe oublie/reinitialise (2026-09-16, voir TODO_UI_MODS.md mod 1) : un mot de
		## passe reinitialise par email (reinitialiser-mdp.html) change le sel ET le hash cote
		## SERVEUR - le hash LOCAL (calcule avec l'ANCIEN sel) ne correspondra alors plus JAMAIS,
		## meme si l'enfant retape le bon nouveau mot de passe, sur CE MEME appareil. Avant
		## d'echouer, on retente donc exactement comme pour un pseudo totalement inconnu de cet
		## appareil (sel/hash obtenus fraichement du serveur) : si ca reussit, c'est la preuve que
		## le mot de passe tape est le bon (juste reinitialise ailleurs) - on se contente alors de
		## RESYNCHRONISER le hash/sel locaux du compte EXISTANT plutot que d'en creer un doublon
		## (voir _resync_password_from_server()).
		return await _resync_password_from_server(login_name, password)

	## Reclame une session serveur MAINTENANT (voir le point 2 du commentaire de fonction) - sert
	## aussi a obtenir un jeton frais tout de suite (evite d'attendre le prochain log_event()/
	## _ensure_server_session() pour ca, voir plus bas dans ce fichier).
	var login_result := await ServerApi.login(login_name, actual_hash)
	if login_result.get("ok", false):
		var data: Dictionary = login_result.get("data", {})
		## Relit l'index : le compte courant (ou la liste) a pu changer pendant l'attente reseau
		## (meme prudence que _do_flush()/_ensure_server_session() plus bas dans ce fichier).
		index = _find_account_index_by_login(login_name)
		if index != -1:
			_accounts[index]["sync_jeton"] = String(data.get("jeton", ""))
			_send_connection_info(String(data.get("jeton", "")))
			## Blocage dur avant confirmation d'email (2026-09-16, voir TODO_UI_MODS.md) : fn_login
			## renvoie desormais aussi "email"/"email_verifie" (schema.sql) - verifie a CHAQUE
			## connexion reussie, pas seulement a la creation. Defaut "true" si la cle est absente
			## (ancien serveur pas encore a jour) : jamais bloquant par erreur, voir le commentaire
			## de current_account_needs_email_verification() plus bas.
			_accounts[index]["email"] = String(data.get("email", _accounts[index].get("email", "")))
			_accounts[index]["email_verifie"] = bool(data.get("email_verifie", true))
			_adopt_server_profile(index, data)
	elif login_result.get("type", "") == "reseau":
		## MODIFIE le 2026-09-17 (2e directive utilisateur du meme jour : "il faut la premiere
		## connexion online pour jouer [...] on reste sur un navigateur web donc pas de chargement =
		## pas d'internet = pas de jeu") : ce cas (reseau/VPS injoignable) "continuait en confiance
		## locale" jusqu'ici, exactement comme avant ce chantier - le mot de passe local venait
		## certes d'etre verifie plus haut, mais le serveur fait desormais AUTORITE (voir "synchro
		## systematique" plus bas) et le jeu ne se joue de toute facon jamais hors d'un navigateur
		## connecte : entrer quand meme aurait recree exactement le probleme que ce chantier corrige
		## (progression divergente le temps que la connexion revienne). Bloque desormais la
		## connexion, exactement comme _login_from_server()/_resync_password_from_server() l'ont
		## toujours fait pour un pseudo inconnu de l'appareil - last_login_error dedie (voir
		## WelcomePanel._on_login_pressed()) pour ne pas afficher a tort "mot de passe incorrect" a
		## un enfant/parent dont les identifiants sont pourtant bons.
		last_login_error = "connexion_requise"
		return false
	else:
		## Tout autre refus serveur (type "serveur", ex.
		## "identifiants_invalides" si le mot de passe a ete change ailleurs entre-temps alors que le
		## hash LOCAL semblait pourtant encore a jour - tres improbable en pratique) : bloque aussi
		## la connexion desormais (meme raisonnement que le cas "reseau" ci-dessus - le serveur fait
		## autorite) - message generique "Pseudo ou mot de passe incorrect" cote WelcomePanel, pas de
		## last_login_error dedie puisque le serveur A repondu, ce n'est donc pas un probleme de
		## connexion a signaler differemment.
		return false

	index = _find_account_index_by_login(login_name)
	if index == -1: # compte retire localement pendant l'attente reseau (tres improbable) - filet
		return false
	account = _accounts[index]
	current_account_id = String(account.get("id", ""))

	## Synchro systematique au login (2026-09-17, directive utilisateur explicite : "on va sur
	## internet pour y jouer, on ne joue jamais en local donc les sauvegardes doivent se faire
	## uniquement en ligne et le jeu doit recuperer l'etat du compte en se synchronisant [...] on
	## passe en mode synchro systematique et check server au login" - voir aussi
	## project_save_sync_architecture.md en memoire projet). AVANT ce chantier, un compte deja
	## connu de CET appareil ne rapatriait plus jamais l'etat serveur apres sa toute premiere
	## connexion locale (seul _login_from_server() ci-dessous le faisait, uniquement pour un
	## pseudo totalement inconnu ici) - le push d'evenements ne faisait que COMPLETER le serveur,
	## jamais l'inverse, d'ou des progressions parallele divergentes entre plusieurs
	## appareils/navigateurs. _sync_account_from_server() pousse d'abord tout evenement local en
	## attente (attend sa fin, voir son commentaire) PUIS rapatrie l'etat COMPLET et fait autorite
	## du serveur - sans effet si totalement hors-ligne, auquel cas on continue en confiance locale
	## comme avant ce chantier.
	await _sync_account_from_server(current_account_id)
	index = _current_account_index()
	if index == -1:
		return false
	account = _accounts[index]

	_apply_account_to_runtime(account)
	_apply_volume_from_profile(account.get("profile", {}))
	_apply_theme_from_profile(account.get("profile", {}))
	_save_to_disk()
	account_logged_in.emit(account.get("profile", {}))
	## Memorise ce pseudo sur cet appareil (2026-09-13, voir PseudoCache) - permet l autocompletion
	## au prochain retour sur cet ecran, voir WelcomePanel.
	PseudoCache.remember(login_name)
	return true

## Recupere un compte existant cote serveur quand son pseudo est inconnu de CET appareil (voir
## login() ci-dessus) : obtient le VRAI sel via fn_obtenir_sel (impossible de calculer le bon
## mdp_hash sans lui sur un appareil qui n'a jamais stocke ce compte localement, voir
## _hash_password), verifie les identifiants via fn_login (qui applique AUSSI la verification "pas
## deja connecte ailleurs", voir le point 2 du commentaire de login() ci-dessus - ce cas remplit
## last_login_error comme dans login()), puis rapatrie le profil (renvoye par fn_login desormais,
## voir schema.sql - nom/prenom/classe/date de naissance/pays ET controle parental/limite
## quotidienne, stockes dans ce meme "profil" cote client) et la progression via
## fn_recuperer_progression pour reconstruire une entree _accounts locale complete. Renvoie false
## SANS distinction d'erreur dans les autres cas (pseudo inconnu, mauvais mot de passe, hors-ligne,
## VPS injoignable...) - meme principe de discretion que login(), et sans jamais bloquer/planter sur
## un souci reseau ici (ServerApi ne leve aucune erreur Godot, voir son commentaire de classe).
func _login_from_server(login_name: String, password: String) -> bool:
	var trimmed_login := login_name.strip_edges()
	if trimmed_login.is_empty():
		return false

	## fn_obtenir_sel ne refuse jamais un pseudo inconnu (renvoie un sel factice mais deterministe
	## pour ne pas laisser deviner l'existence d'un compte, voir schema.sql) : un echec ici ne peut
	## donc etre qu'un probleme reseau/serveur (2026-09-17, chantier "premiere connexion online
	## obligatoire" - voir le commentaire de login() plus haut).
	var sel_result := await ServerApi.obtenir_sel(trimmed_login)
	if not sel_result.get("ok", false):
		last_login_error = "connexion_requise"
		return false
	var salt := String(sel_result.get("data", ""))
	var mdp_hash := _hash_password(password, salt)

	var login_result := await ServerApi.login(trimmed_login, mdp_hash)
	if not login_result.get("ok", false):
		if login_result.get("type", "") == "reseau":
			last_login_error = "connexion_requise"
		## Sinon (refus serveur du type "identifiants_invalides") : message generique "Pseudo ou mot
		## de passe incorrect" cote WelcomePanel, cas normal pour un pseudo inconnu de l'appareil.
		return false
	var login_data: Dictionary = login_result.get("data", {})
	var jeton := String(login_data.get("jeton", ""))
	var compte_id := String(login_data.get("compte_id", ""))
	var profil: Dictionary = login_data.get("profil", {})
	if jeton.is_empty() or compte_id.is_empty():
		return false

	## Connexion reussie mais la connexion a lache PENDANT la recuperation de la progression : meme
	## chantier que ci-dessus, message dedie plutot que le "Pseudo ou mot de passe incorrect"
	## generique - les identifiants venaient pourtant d'etre confirmes bons par le serveur.
	var progression_result := await ServerApi.recuperer_progression(jeton)
	if not progression_result.get("ok", false):
		last_login_error = "connexion_requise"
		return false
	var data: Dictionary = progression_result.get("data", {})

	## Repart d'un etat neuf avant d'appliquer la progression distante, meme logique que
	## create_account() plus haut (pas de residu d'un compte precedemment connecte dans cette meme
	## session).
	Economy.reset()
	CardCollection.reset()
	ChallengeTracker.reset()
	ProfSkins.reset()
	ClassroomDecor.reset()
	ClassroomMusic.reset()

	var account := {
		"id": compte_id,
		"login": trimmed_login,
		"password_hash": mdp_hash,
		"password_salt": salt,
		"profile": profil,
		"economy": data.get("economy", {}),
		"cards": data.get("cards", {}),
		"defis": data.get("defis", {}),
		"prof_skins": data.get("prof_skins", {"unlocked": {}, "active": {}}),
		"classroom_decor": data.get("classroom_decor", {"unlocked": {}, "active": {}}),
		"classroom_music": data.get("classroom_music", {"unlocked": {}, "active": {}}),
		"tirages": data.get("tirages", {}) if data.get("tirages") is Dictionary else {},
		## Deja rapatrie a l'instant depuis le serveur : un jeton flambant neuf, aucune raison de le
		## jeter puis en redemander un autre au prochain log_event() (voir _ensure_server_session()).
		"sync_jeton": jeton,
		"sync_evenements": [],
		## Le profil VIENT d'etre lu depuis le serveur : par definition synchronise a cet instant
		## (voir "profil_synchronise" dans create_account()/update_current_profile() plus haut/bas).
		"profil_synchronise": true,
		## Blocage dur avant confirmation d'email (2026-09-16, meme chantier que ci-dessus, voir
		## login()) : fn_login renvoie aussi "email"/"email_verifie" desormais.
		"email": String(login_data.get("email", "")),
		"email_verifie": bool(login_data.get("email_verifie", true)),
	}
	_accounts.append(account)
	current_account_id = compte_id
	_send_connection_info(jeton)
	_apply_account_to_runtime(account)
	_apply_volume_from_profile(account["profile"])
	_apply_theme_from_profile(account["profile"])
	_save_to_disk()
	account_logged_in.emit(account["profile"])
	PseudoCache.remember(trimmed_login)
	return true

## Synchro systematique d'un compte DEJA connu localement (2026-09-17, chantier "synchro
## systematique et check server au login" - voir le commentaire de login() ci-dessus pour le
## contexte complet). Appelee par login() ET _resync_password_from_server() (les deux chemins de
## connexion d'un compte deja present dans _accounts). Deroulement en 2 temps, dans cet ordre
## PRECIS :
##   1) Pousse d'abord tout evenement local encore en attente (_flush_pending_events(), attend
##      REELLEMENT sa fin ici, contrairement a l'ancien appel "tire et oublie" en fin de login()) -
##      pour ne pas ecraser juste apres, a l'etape 2, des gains obtenus hors-ligne sur CET appareil
##      mais pas encore transmis au serveur.
##   2) Rapatrie ENSUITE l'etat complet et fait AUTORITE du serveur (fn_recuperer_progression) et
##      l'ecrase tel quel en local - le serveur est la source de verite unique (le jeu ne se joue
##      jamais hors-ligne, voir la directive utilisateur citee dans login()) : c'est ce qui permet
##      a un appareil de rattraper une progression obtenue entre-temps sur un AUTRE appareil/
##      navigateur, ce qui ne se produisait encore jamais avant ce chantier.
## Relit le jeton juste avant l'etape 2 (et non celui capture avant l'etape 1) : _ensure_server_
## session() (appelee en cascade par le flush) a pu en obtenir un tout frais entre-temps si aucun
## n'existait encore (voir son commentaire plus bas dans ce fichier) - l'utiliser immediatement
## evite d'echouer bêtement le pull pour un compte qui vient tout juste d'obtenir sa toute premiere
## session. Ne synchronise QUE la progression (economie/cartes/defis/skins prof/decors/musiques de
## classe) : le PROFIL suit son propre mecanisme de synchro dedie (voir "profil_synchronise" et
## update_current_profile() plus bas) et n'est volontairement PAS ecrase ici, pour ne pas perdre un
## reglage de controle parental modifie hors-ligne sur cet appareil et pas encore pousse. Renvoie
## false sans qu'aucun etat local ne soit modifie des qu'une etape echoue (hors-ligne, jeton
## introuvable, VPS injoignable...) - jamais bloquant pour l'appelant, qui continue alors en
## confiance locale exactement comme avant ce chantier.
## Profil renvoye par fn_login (2026-11-29, bug signale par Steve : controle parental regle sur
## l'iPad absent a la reconnexion sur la tablette Samsung). login()/_resync_password_from_server()
## (compte DEJA connu de cet appareil) ignoraient le "profil" renvoye par fn_login : seul
## _login_from_server() (pseudo inconnu de l'appareil) l'utilisait. Un appareil qui avait deja vu
## le compte gardait donc pour toujours son ancien profil local (limites_classes, mot de passe
## parental...), et pouvait meme le repousser au serveur a la prochaine modif. Le serveur fait
## desormais autorite sur le profil a chaque connexion, SAUF si cet appareil a lui-meme une
## modification de profil pas encore confirmee ("profil_synchronise" a false) : on la garde alors,
## elle sera poussee par _retry_profile_sync_if_needed().
func _adopt_server_profile(index: int, login_data: Dictionary) -> void:
	var server_profile: Variant = login_data.get("profil")
	if not (server_profile is Dictionary) or (server_profile as Dictionary).is_empty():
		return
	if not _accounts[index].get("profil_synchronise", true):
		return
	_accounts[index]["profile"] = (server_profile as Dictionary).duplicate(true)
	_accounts[index]["profil_synchronise"] = true

func _sync_account_from_server(account_id: String) -> bool:
	## false ici (voir le commentaire de parametre de _flush_pending_events()) : un echec de push a
	## CE stade (juste apres un login) suit le repli deja documente de login()/
	## _resync_password_from_server() ("continue en confiance locale"), pas encore une deconnexion
	## en cours de partie au sens strict de la directive "synchro systematique".
	await _flush_pending_events(false)
	var index := _current_account_index()
	if index == -1 or String(_accounts[index].get("id", "")) != account_id:
		return false
	## Historique de tirage en attente d'envoi (2026-09-28) : pousse d'abord, comme les evenements.
	await _push_draw_states(index)
	index = _current_account_index()
	if index == -1 or String(_accounts[index].get("id", "")) != account_id:
		return false
	var jeton: String = _accounts[index].get("sync_jeton", "")
	if jeton.is_empty():
		return false
	var progression_result := await ServerApi.recuperer_progression(jeton)
	if not progression_result.get("ok", false):
		return false
	## Relit l'index par id APRES l'attente reseau : meme prudence que _do_flush()/
	## _ensure_server_session() plus bas dans ce fichier (_accounts a pu changer entre-temps).
	index = _current_account_index()
	if index == -1 or String(_accounts[index].get("id", "")) != account_id:
		return false
	var data: Dictionary = progression_result.get("data", {})
	_accounts[index]["economy"] = data.get("economy", {})
	_accounts[index]["cards"] = data.get("cards", {})
	_accounts[index]["defis"] = data.get("defis", {})
	_accounts[index]["prof_skins"] = data.get("prof_skins", {"unlocked": {}, "active": {}})
	_accounts[index]["classroom_decor"] = data.get("classroom_decor", {"unlocked": {}, "active": {}})
	_accounts[index]["classroom_music"] = data.get("classroom_music", {"unlocked": {}, "active": {}})
	## Historique de tirage (2026-09-28) : celui du serveur fait foi, sauf pour les cles encore en
	## attente d'envoi depuis cet appareil. Si le serveur ne renvoie pas "tirages" (script
	## server/tirages.sql pas encore passe), on garde l'historique local tel quel.
	var server_draws: Variant = data.get("tirages")
	if server_draws is Dictionary:
		var merged: Dictionary = (server_draws as Dictionary).duplicate(true)
		var local_draws: Dictionary = _accounts[index].get("tirages", {})
		for key: Variant in (_accounts[index].get("tirages_a_envoyer", []) as Array):
			if local_draws.has(key):
				merged[key] = local_draws[key]
		_accounts[index]["tirages"] = merged
	## Parties du jour (limite du controle parental) : le compteur n'etait garde qu'en local, il
	## repartait donc de 0 sur un autre appareil/navigateur (2026-11-25). Depuis le 2026-11-28 le
	## serveur renvoie le detail par classe/matiere, voir _merge_server_play_counts.
	_merge_server_play_counts(index, data)
	return true

## Cree un nouveau compte et connecte immediatement dessus. [profile] attend les cles nom/prenom/
## classe (int GradeLevel.Grade)/date_naissance (Dictionary annee/mois/jour)/pays (String, "fr"
## pour l'instant, voir assets/flags/). Renvoie "" en cas de succes, ou un message d'erreur a
## afficher tel quel (pseudo deja pris, mot de passe trop court...).
func create_account(login_name: String, password: String, profile: Dictionary) -> String:
	var trimmed_login := login_name.strip_edges()
	if trimmed_login.is_empty():
		return "Le pseudo ne peut pas être vide."
	if password.length() < MIN_PASSWORD_LENGTH:
		return "Le mot de passe doit faire au moins %d caractères." % MIN_PASSWORD_LENGTH
	if is_login_taken(trimmed_login):
		return "Ce pseudo est déjà pris."

	## Repart d'un etat neuf (pas de residu d'un compte precedemment connecte dans cette meme
	## session) - la classe choisie ici reste une donnee de profil purement declarative depuis le
	## retrait de GradeUnlock (2026-08-29) : toutes les classes sont accessibles des le depart.
	Economy.reset()
	CardCollection.reset()
	ChallengeTracker.reset()
	ProfSkins.reset()
	ClassroomDecor.reset()
	ClassroomMusic.reset()

	var salt := _generate_random_hex(SALT_BYTE_LENGTH)
	var account := {
		"id": _generate_random_hex(SALT_BYTE_LENGTH),
		"login": trimmed_login,
		"password_hash": _hash_password(password, salt),
		"password_salt": salt,
		"profile": profile.duplicate(true),
		"economy": Economy.serialize(),
		"cards": CardCollection.serialize(),
		"defis": ChallengeTracker.serialize(),
		"prof_skins": ProfSkins.serialize(),
		"classroom_decor": ClassroomDecor.serialize(),
		"classroom_music": ClassroomMusic.serialize(),
		## Chantier "sauvegarde serveur" (2026-09-13, voir log_event()/_flush_pending_events() plus
		## bas) : "sync_jeton" est le jeton de session Supabase courant (vide tant qu'aucune synchro
		## n'a encore reussi, voir _ensure_server_session()) ; "sync_evenements" est la file locale
		## des evenements pas encore confirmes par le serveur (voir fn_pousser_evenements dans
		## schema.sql) - vide a la creation, se remplit au premier gain de pieces/carte/etc.
		"sync_jeton": "",
		"sync_evenements": [],
		## Chantier "connexion cross-device" (2026-09-13, voir update_current_profile() plus bas) :
		## le profil VIENT d'etre envoye tel quel a fn_creer_compte via _register_account_on_server()
		## juste en dessous - synchronise a cet instant, tant qu'aucune modification locale
		## ulterieure (update_current_profile()) ne le repasse a false.
		"profil_synchronise": true,
	}
	_accounts.append(account)
	current_account_id = account["id"]
	_apply_volume_from_profile(account["profile"])
	_apply_theme_from_profile(account["profile"])
	_save_to_disk()
	account_logged_in.emit(account["profile"])
	PseudoCache.remember(trimmed_login)
	## Enregistre le compte cote serveur DES MAINTENANT, sans attendre un premier evenement de
	## progression (2026-09-13, retour utilisateur : une maitresse qui cree des comptes en serie
	## pour toute sa classe ne va pas elle-meme "jouer" pour declencher la 1ere synchro - voir
	## _ensure_server_session()/log_event() plus bas, qui ne synchronisaient jusqu'ici qu'au premier
	## gain de piece/achat/etc. - un enfant doit pouvoir se connecter et retrouver son compte, meme
	## encore vide, depuis un AUTRE appareil des la creation). Fire-and-forget (voir
	## _register_account_on_server() plus bas) : jamais bloquant, la creation locale a deja reussi
	## juste au-dessus et l'ecran a deja bascule sur le jeu, meme hors-ligne.
	_register_account_on_server(_accounts.size() - 1)
	return ""

## Cree un compte DEPUIS LE FORMULAIRE DE CREATION EN LIGNE (email + captcha, voir
## project_auth_creation_comptes.md et WelcomePanel._on_create_pressed()) - a la difference de
## create_account() ci-dessus (offline-first, JAMAIS bloquant, synchro serveur en arriere-plan sans
## captcha), cette version ATTEND la reponse du serveur (ServerApi.creer_compte_public()) AVANT de
## creer quoi que ce soit en local : le captcha resolu est une preuve VALIDE UNE SEULE FOIS
## cote serveur, un compte cree localement sans confirmation serveur perdrait cette preuve pour
## toujours (fn_renvoyer_verification exige un email deja enregistre sur le compte, voir
## schema.sql - impossible de "rattraper" apres coup sans redemander un nouveau captcha). Utilisee
## UNIQUEMENT quand un email est fourni - sans email, create_account() ci-dessus reste le chemin
## normal (aucun reseau requis, aucun captcha).
## Renvoie "" en cas de succes, ou un message d'erreur a afficher tel quel (meme convention que
## create_account()).
func create_account_online(login_name: String, password: String, profile: Dictionary, email: String, turnstile_token: String, code_captcha: String) -> String:
	var trimmed_login := login_name.strip_edges()
	if trimmed_login.is_empty():
		return "Le pseudo ne peut pas être vide."
	if password.length() < MIN_PASSWORD_LENGTH:
		return "Le mot de passe doit faire au moins %d caractères." % MIN_PASSWORD_LENGTH
	## Filtre local en 1er rideau seulement (meme verification que create_account() ci-dessus) : le
	## serveur reste l'arbitre final au niveau GLOBAL (fn_creer_compte suffixe automatiquement en
	## cas de collision avec un compte cree depuis un AUTRE appareil, voir final_login plus bas) -
	## ce filtre local evite juste un aller-retour reseau + une consommation de captcha inutiles
	## pour un pseudo deja pris SUR CET APPAREIL.
	if is_login_taken(trimmed_login):
		return "Ce pseudo est déjà pris."

	var salt := _generate_random_hex(SALT_BYTE_LENGTH)
	var id := _generate_random_hex(SALT_BYTE_LENGTH)
	var password_hash := _hash_password(password, salt)

	var result := await ServerApi.creer_compte_public(id, trimmed_login, password_hash, salt, profile, email, turnstile_token, code_captcha)
	if not result.get("ok", false):
		return _describe_public_creation_error(String(result.get("message", "")))

	## Repart d'un etat neuf (voir create_account() ci-dessus, meme raison) - APRES la reponse
	## serveur seulement : rien n'est cree/reinitialise localement si le serveur refuse la demande.
	Economy.reset()
	CardCollection.reset()
	ChallengeTracker.reset()
	ProfSkins.reset()
	ClassroomDecor.reset()
	ClassroomMusic.reset()

	var data: Dictionary = result.get("data", {})
	## final_login/final_id : ce que le serveur a REELLEMENT enregistre (voir fn_creer_compte_public
	## dans schema.sql, qui reutilise fn_creer_compte) - peut differer de [trimmed_login]/[id] si un
	## autre appareil a cree entre-temps un compte avec le meme pseudo (suffixe automatique cote
	## serveur, aucune erreur dans ce cas, voir commentaire de creer_compte() dans server_api.gd).
	var final_login := String(data.get("login", trimmed_login))
	var final_id := String(data.get("id", id))
	var account := {
		"id": final_id,
		"login": final_login,
		"password_hash": password_hash,
		"password_salt": salt,
		"profile": profile.duplicate(true),
		"economy": Economy.serialize(),
		"cards": CardCollection.serialize(),
		"defis": ChallengeTracker.serialize(),
		"prof_skins": ProfSkins.serialize(),
		"classroom_decor": ClassroomDecor.serialize(),
		"classroom_music": ClassroomMusic.serialize(),
		"sync_jeton": "",
		"sync_evenements": [],
		"profil_synchronise": true,
		## Compte cree via le formulaire en ligne (voir fn_creer_compte_public) - "email_envoye"
		## reflete uniquement l'envoi Brevo (jamais si l'enfant/le parent a clique sur le lien,
		## email_verifie n'est nulle part encore lu par ce client), voir
		## project_auth_creation_comptes.md. Aucun bouton "renvoyer" cote UI pour l'instant (chantier
		## suivant, voir ServerApi.renvoyer_verification()) - ces 2 champs suffisent a le construire
		## plus tard sans nouvelle migration de savegame.json.
		"email": email,
		"email_envoye": bool(data.get("email_envoye", false)),
		## Blocage dur avant confirmation d'email (2026-09-16, voir TODO_UI_MODS.md) : un compte
		## flambant neuf n'a par definition jamais confirme son email - voir WelcomePanel.
		## _on_create_pressed(), qui affiche desormais l'ecran "Vérifie ta boîte mail" plutot que
		## d'entrer directement dans le jeu.
		"email_verifie": false,
	}
	_accounts.append(account)
	current_account_id = final_id
	_apply_volume_from_profile(account["profile"])
	_apply_theme_from_profile(account["profile"])
	_save_to_disk()
	account_logged_in.emit(account["profile"])
	PseudoCache.remember(final_login)
	return ""

## Traduit en texte affichable les messages d'erreur de fn_creer_compte_public (schema.sql) - voir
## WelcomePanel, qui affiche ce texte directement dans CreateErrorLabel. "" (chaine vide) couvre le
## cas reseau (voir ServerApi._call_rpc(), {"type": "reseau", ...} n'a pas toujours de "message").
func _describe_public_creation_error(message: String) -> String:
	match message:
		"captcha_invalide":
			return "La vérification anti-robot a échoué, réessaie."
		"captcha_non_configure":
			return "La vérification anti-robot n'est pas disponible pour le moment, réessaie plus tard."
		"trop_de_creations":
			return "Trop de comptes créés en peu de temps, réessaie dans une minute."
		"":
			return "Impossible de contacter le serveur, vérifie ta connexion internet et réessaie."
		_:
			return "Une erreur est survenue (%s), réessaie." % message

## Deconnecte le compte courant (sauvegarde d'abord sa progression) et remet Economy/
## CardCollection/ChallengeTracker a un etat neutre, pour que WelcomePanel ne montre
## jamais les donnees d'un compte a un autre pendant la transition. Pas encore appele depuis
## l'UI (aucun bouton "Se deconnecter" cree pour l'instant) - disponible pour plus tard.
## [raison] (2026-11-08, page admin) : "quitte" pour une deconnexion volontaire, "erreur_serveur"
## depuis _disconnect_due_to_server_failure() - transmise au serveur (table connexions).
func logout(raison: String = "quitte", detail: String = "") -> void:
	if current_account_id.is_empty():
		return
	save_current_account()
	## Libere IMMEDIATEMENT la place cote serveur (2026-09-13, chantier "conflit de connexion") -
	## MODIFIE le 2026-09-20 : une reconnexion (meme appareil ou un autre) reussit de toute facon
	## toujours immediatement depuis ce jour (fn_login evince desormais la session existante au lieu
	## de la refuser, voir schema.sql) - cet appel reste utile pour liberer la ligne proprement tout
	## de suite plutot que d'attendre. Fire-and-forget (voir _notify_server_logout() plus bas, meme
	## principe que _delete_account_on_server()) : la deconnexion locale n'attend jamais le reseau.
	## Efface aussi le jeton local tout de suite : il vient d'etre invalide cote serveur, plus la
	## peine de le garder en cache (le prochain login() en obtiendra un nouveau).
	var index := _current_account_index()
	if index != -1:
		var jeton := String(_accounts[index].get("sync_jeton", ""))
		if not jeton.is_empty():
			_notify_server_logout(jeton, raison, detail)
			_accounts[index]["sync_jeton"] = ""
	current_account_id = ""
	Economy.reset()
	CardCollection.reset()
	ChallengeTracker.reset()
	ProfSkins.reset()
	ClassroomDecor.reset()
	ClassroomMusic.reset()
	_reset_volume_to_default()
	_reset_theme_to_default()
	account_logged_out.emit()

## true pendant qu'un _disconnect_due_to_server_failure() est deja en cours pour ce compte (voir
## juste en dessous) - evite un double logout()/double message si plusieurs envois en vol echouent
## en meme temps (ex. un log_event() ET update_current_profile() tous deux en cours au moment ou la
## connexion tombe).
var _disconnecting_due_to_server_failure := false

## Texte affiche par WelcomePanel (voir _on_server_connection_lost()) quand cette fonction force
## une deconnexion - un seul message generique, jamais de distinction technique (reseau, session
## perimee, autre appareil deja connecte...) affichee a l'enfant/au parent, voir le commentaire de
## cette fonction.
const SERVER_CONNECTION_LOST_MESSAGE := "Connexion au serveur perdue. Reconnecte-toi pour continuer."

## Deconnecte de force le compte courant suite a l'echec d'un envoi cense etre confirme par le
## serveur (2026-09-17, directive utilisateur explicite, voir le commentaire de
## server_connection_lost ci-dessus) : "on va sur internet pour y jouer, on ne joue jamais en local
## [...] chaque mise a jour des infos de jeu (gain de piece, utilisation des pieces, maj des infos
## parentales etc) doit etre uploadee et confirmee a chaque fois, si la connexion internet est
## rompue lors d'un update on ajoute un message deconnexion du serveur et le jeu revient sur la
## page d'intro en deconnectant le compte". Appelee par _flush_pending_events() (evenements de
## progression - gains/depenses de pieces, cartes, defis...) et _push_profile_to_server() (profil/
## controle parental) des qu'un envoi echoue, quelle qu'en soit la cause precise (reseau coupe, VPS
## injoignable, session expiree, ou meme un autre appareil connecte entre-temps sur ce compte - dans
## TOUS ces cas, continuer a jouer localement sans confirmation reviendrait exactement au probleme
## que ce chantier corrige : une progression qui diverge du serveur, voir
## project_save_sync_architecture.md en memoire projet). Reutilise logout() tel quel (sauvegarde
## locale au passage - un simple miroir/cache, plus jamais la source de verite pendant qu'on joue -
## puis reinitialise Economy/CardCollection/etc. et emet account_logged_out, deja ecoute par
## WelcomePanel pour revenir sur l'ecran d'accueil) : server_connection_lost n'est emis QU'APRES,
## pour se superposer a ce retour deja en place plutot que de le dupliquer (voir
## _on_server_connection_lost() dans welcome_panel.gd). _disconnecting_due_to_server_failure evite
## un double declenchement si plusieurs echecs arrivent au meme instant (voir sa declaration
## ci-dessus) - sans compte connecte, ne fait rien (rien a deconnecter, ex. l'echec survient alors
## que le joueur vient deja de se deconnecter par un autre chemin pendant l'attente reseau).
func _disconnect_due_to_server_failure() -> void:
	if current_account_id.is_empty() or _disconnecting_due_to_server_failure:
		return
	_disconnecting_due_to_server_failure = true
	logout("erreur_serveur")
	server_connection_lost.emit(SERVER_CONNECTION_LOST_MESSAGE)
	_disconnecting_due_to_server_failure = false

## Wrapper fire-and-forget autour de ServerApi.deconnecter() (meme raison que
## _register_account_on_server() plus bas : absorber la valeur de retour Dictionary proprement, pas
## de logique en plus ici - la deconnexion locale est deja actee par logout() avant meme cet appel).
func _notify_server_logout(jeton: String, raison: String = "quitte", detail: String = "") -> void:
	await ServerApi.deconnecter(jeton, raison, detail)

## Envoie navigateur + plateforme de la session qui vient d'etre ouverte (2026-11-08, page admin,
## voir fn_infos_connexion dans server/admin_1_collecte.sql). Fire-and-forget comme
## _notify_server_logout() : un echec ne gene jamais le joueur. JavaScriptBridge n'existe que sur
## l'export Web (d'ou la garde OS.has_feature("web")) ; ailleurs (editeur, export PC) on envoie
## juste OS.get_name().
func _send_connection_info(jeton: String) -> void:
	if jeton.is_empty():
		return
	var navigateur := ""
	var plateforme := OS.get_name()
	if OS.has_feature("web"):
		var ua: Variant = JavaScriptBridge.eval("navigator.userAgent")
		if ua is String:
			navigateur = ua
		var pf: Variant = JavaScriptBridge.eval("(navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || ''")
		if pf is String and not (pf as String).is_empty():
			plateforme = pf
	await ServerApi.infos_connexion(jeton, navigateur, plateforme)

func get_current_profile() -> Dictionary:
	var index := _current_account_index()
	if index == -1:
		return {}
	return _accounts[index].get("profile", {})

## Met a jour le profil (nom/prenom/classe/date de naissance/pays + controle parental/limite
## quotidienne, tout ce qui vit dans ce Dictionary - voir la future section "Informations
## personnelles" du menu) du compte connecte. Ne touche pas au mot de passe ni a la progression.
## Pousse desormais AUSSI vers le serveur (2026-09-13, chantier "connexion cross-device", voir
## project_save_sync_architecture.md en memoire projet - jusqu'ici, seul le profil de CREATION
## etait envoye, une modification ulterieure ne suivait jamais sur un autre appareil) : marque
## "profil_synchronise" a false avant la tentative (retente par le minuteur de secours, voir
## _setup_sync_retry_timer(), si hors-ligne au moment de l'appel), fire-and-forget (voir
## _push_profile_to_server() plus bas, jamais bloquant, meme philosophie que le reste de ce
## fichier).
func update_current_profile(profile: Dictionary) -> void:
	var index := _current_account_index()
	if index == -1:
		return
	_accounts[index]["profile"] = profile.duplicate(true)
	_accounts[index]["profil_synchronise"] = false
	_save_to_disk()
	_push_profile_to_server(index)

## Pseudo/email du compte CONNECTE (2026-09-16, voir TODO_UI_MODS.md mods 6/7) - contrairement au
## "profil" (nom/prenom/date de naissance/pays), ce sont des colonnes du COMPTE cote serveur (voir
## schema.sql), pas du jsonb "profil" - d'ou ces 2 accesseurs dedies plutot qu'une cle de plus dans
## get_current_profile(). "email" est absent (chaine vide) pour un compte cree AVANT que l'email
## devienne obligatoire (2026-09-15) ou enregistre en silence par _ensure_server_session().
func get_current_login() -> String:
	var index := _current_account_index()
	if index == -1:
		return ""
	return String(_accounts[index].get("login", ""))

func get_current_email() -> String:
	var index := _current_account_index()
	if index == -1:
		return ""
	return String(_accounts[index].get("email", ""))

## Blocage dur avant confirmation d'email (2026-09-16, voir TODO_UI_MODS.md, bug "acces au jeu
## possible avant confirmation d'email") : vrai UNIQUEMENT si le compte a un email enregistre ET
## que ce dernier n'est pas confirme - un compte SANS email (cree avant que l'email devienne
## obligatoire, ou enregistrement silencieux via _ensure_server_session()) n'a rien a confirmer et
## n'est donc JAMAIS bloque, meme si "email_verifie" vaut false par defaut cote serveur pour lui
## aussi (voir schema.sql, "email_verifie boolean not null default false" - cette colonne ne
## distingue pas a elle seule "pas d'email" de "email pas confirme"). "email_verifie" reflete la
## derniere reponse SERVEUR connue (rafraichie a chaque login()/recheck_email_verification()) - la
## DECISION (2026-09-16, confirmee explicitement) est de bloquer aussi HORS-LIGNE si la derniere
## valeur connue est "non confirme" : pas de traitement special ici, cette fonction lit juste l'etat
## local tel quel, qu'il vienne d'un appel reseau recent ou d'une session precedente.
func current_account_needs_email_verification() -> bool:
	var index := _current_account_index()
	if index == -1:
		return false
	var account: Dictionary = _accounts[index]
	return not String(account.get("email", "")).is_empty() and not bool(account.get("email_verifie", true))

## "Renvoyer l'email" (EmailPendingSection) - obtient un jeton si besoin (compte flambant neuf deja
## muni du sien, mais un jeton peut avoir expire entretemps) avant d'appeler ServerApi directement.
func resend_email_verification() -> Dictionary:
	var index := _current_account_index()
	if index == -1:
		return {"ok": false}
	if String(_accounts[index].get("sync_jeton", "")).is_empty():
		if not await _ensure_server_session(index):
			return {"ok": false, "type": "reseau"}
		index = _current_account_index()
		if index == -1:
			return {"ok": false}
	var jeton := String(_accounts[index].get("sync_jeton", ""))
	if jeton.is_empty():
		return {"ok": false}
	return await ServerApi.renvoyer_verification(jeton)

## "J'ai confirmé, vérifier à nouveau" (EmailPendingSection) - interroge fn_statut_email sans
## repasser par un login() complet (le compte est deja connecte, juste en attente de confirmation).
## Met a jour le cache local "email_verifie" au passage, comme login() le fait deja.
func recheck_email_verification() -> bool:
	var index := _current_account_index()
	if index == -1:
		return false
	if String(_accounts[index].get("sync_jeton", "")).is_empty():
		if not await _ensure_server_session(index):
			return false
		index = _current_account_index()
		if index == -1:
			return false
	var jeton := String(_accounts[index].get("sync_jeton", ""))
	if jeton.is_empty():
		return false
	var result := await ServerApi.statut_email(jeton)
	if not result.get("ok", false):
		return false
	var verifie := bool(result.get("data", {}).get("email_verifie", false))
	index = _current_account_index()
	if index != -1:
		_accounts[index]["email_verifie"] = verifie
		_save_to_disk()
	return verifie

## "Mot de passe oublié" (2026-09-16, voir TODO_UI_MODS.md mod 1) : PAS d'authentification requise
## (c'est justement le mot de passe qui est oublie) - passe [login_or_email] tel quel, le serveur
## decide lui-meme s'il correspond a un pseudo ou un email (voir fn_demander_reinitialisation_mdp
## dans schema.sql). Le retour ne distingue JAMAIS "compte inexistant" de "email envoye" (voir
## WelcomePanel._on_forgot_send_pressed(), qui affiche toujours le meme message) - seul un
## probleme reseau AVERE ({"type": "reseau"}) change l'affichage cote appelant.
func request_password_reset(login_or_email: String) -> Dictionary:
	return await ServerApi.demander_reinitialisation_mdp(login_or_email)

## Change le pseudo du compte connecte - vide localement ET cote serveur (voir
## fn_changer_login dans schema.sql, qui refuse un pseudo deja pris par un AUTRE compte). Renvoie
## "" en cas de succes, un message a afficher tel quel sinon (meme convention que create_account()).
func change_login(new_login: String) -> String:
	var trimmed := new_login.strip_edges()
	if trimmed.is_empty():
		return "Le pseudo ne peut pas être vide."
	var index := _current_account_index()
	if index == -1:
		return "Aucun compte connecté."
	if not await _ensure_server_session(index):
		return "Impossible de contacter le serveur, réessaie plus tard."
	index = _current_account_index()
	if index == -1:
		return "Aucun compte connecté."
	var jeton := String(_accounts[index].get("sync_jeton", ""))
	var result := await ServerApi.changer_login(jeton, trimmed)
	if not result.get("ok", false):
		var message := String(result.get("message", ""))
		if message == "pseudo_indisponible":
			return "Ce pseudo est déjà pris."
		return "Impossible de contacter le serveur, réessaie plus tard."
	var old_login := String(_accounts[index].get("login", ""))
	index = _current_account_index()
	if index != -1:
		_accounts[index]["login"] = String(result.get("data", {}).get("login", trimmed))
		_save_to_disk()
	PseudoCache.forget(old_login)
	PseudoCache.remember(trimmed)
	return ""

## Change l'email du compte connecte - repart d'une verification NEUVE (voir fn_changer_email dans
## schema.sql : email_verifie remis a false, nouveau lien envoye), meme raison que create_account_
## online() : une adresse remplacee n'a par definition jamais ete confirmee ELLE-MEME.
func change_email(new_email: String) -> String:
	var trimmed := new_email.strip_edges()
	if trimmed.is_empty() or not trimmed.contains("@"):
		return "Cette adresse email n'a pas l'air valide."
	var index := _current_account_index()
	if index == -1:
		return "Aucun compte connecté."
	if not await _ensure_server_session(index):
		return "Impossible de contacter le serveur, réessaie plus tard."
	index = _current_account_index()
	if index == -1:
		return "Aucun compte connecté."
	var jeton := String(_accounts[index].get("sync_jeton", ""))
	var result := await ServerApi.changer_email(jeton, trimmed)
	if not result.get("ok", false):
		return "Impossible de contacter le serveur, réessaie plus tard."
	index = _current_account_index()
	if index != -1:
		_accounts[index]["email"] = trimmed
		_accounts[index]["email_verifie"] = false
		_save_to_disk()
	return ""

## Change le mot de passe du compte connecte - verifie l'ANCIEN mot de passe LOCALEMENT d'abord
## (pas d'appel reseau gaspille sur une simple faute de frappe), genere un sel NEUF (voir
## fn_changer_mot_de_passe dans schema.sql, meme raison que create_account() : jamais reutiliser un
## sel existant).
func change_password(current_password: String, new_password: String) -> String:
	var index := _current_account_index()
	if index == -1:
		return "Aucun compte connecté."
	var account: Dictionary = _accounts[index]
	var expected_hash: String = account.get("password_hash", "")
	var current_hash := _hash_password(current_password, String(account.get("password_salt", "")))
	if current_hash != expected_hash:
		return "Le mot de passe actuel est incorrect."
	if new_password.length() < MIN_PASSWORD_LENGTH:
		return "Le nouveau mot de passe doit faire au moins %d caractères." % MIN_PASSWORD_LENGTH

	if not await _ensure_server_session(index):
		return "Impossible de contacter le serveur, réessaie plus tard."
	index = _current_account_index()
	if index == -1:
		return "Aucun compte connecté."
	var jeton := String(_accounts[index].get("sync_jeton", ""))
	var new_salt := _generate_random_hex(SALT_BYTE_LENGTH)
	var new_hash := _hash_password(new_password, new_salt)
	var result := await ServerApi.changer_mot_de_passe(jeton, new_hash, new_salt)
	if not result.get("ok", false):
		return "Impossible de contacter le serveur, réessaie plus tard."
	index = _current_account_index()
	if index != -1:
		_accounts[index]["password_hash"] = new_hash
		_accounts[index]["password_salt"] = new_salt
		_save_to_disk()
	return ""

## Voir le point d'appel dans login() ci-dessus (mot de passe reinitialise par email, changement de
## sel cote serveur) - retrouve [login_name] par SON PSEUDO (pas par index, deja invalide par
## l'await qui precede l'appel a cette fonction) exactement comme _login_from_server(), mais met a
## jour le compte EXISTANT au lieu d'en ajouter un nouveau (voir son commentaire pour le detail des
## champs copies).
func _resync_password_from_server(login_name: String, password: String) -> bool:
	var trimmed_login := login_name.strip_edges()
	## Meme raisonnement que _login_from_server() (fn_obtenir_sel ne refuse jamais un pseudo
	## existant, voir schema.sql) : un echec ici est forcement reseau/serveur, jamais "mauvais
	## pseudo" (2026-09-17, chantier "premiere connexion online obligatoire").
	var sel_result := await ServerApi.obtenir_sel(trimmed_login)
	if not sel_result.get("ok", false):
		last_login_error = "connexion_requise"
		return false
	var salt := String(sel_result.get("data", ""))
	var mdp_hash := _hash_password(password, salt)

	var login_result := await ServerApi.login(trimmed_login, mdp_hash)
	if not login_result.get("ok", false):
		if login_result.get("type", "") == "reseau":
			last_login_error = "connexion_requise"
		## Sinon (refus serveur du type "identifiants_invalides") : mot de passe reellement
		## incorrect, message generique cote WelcomePanel - le cas le plus courant pour arriver ici
		## (voir login(), qui n'appelle cette fonction que si le hash LOCAL ne correspondait pas).
		return false
	var data: Dictionary = login_result.get("data", {})
	var jeton := String(data.get("jeton", ""))
	if jeton.is_empty():
		return false

	var index := _find_account_index_by_login(trimmed_login)
	if index == -1:
		return false
	_accounts[index]["password_hash"] = mdp_hash
	_accounts[index]["password_salt"] = salt
	_accounts[index]["sync_jeton"] = jeton
	_send_connection_info(jeton)
	_accounts[index]["email"] = String(data.get("email", _accounts[index].get("email", "")))
	_accounts[index]["email_verifie"] = bool(data.get("email_verifie", true))
	_adopt_server_profile(index, data)
	var account: Dictionary = _accounts[index]
	current_account_id = String(account.get("id", ""))

	## Synchro systematique au login (voir le commentaire complet sur _sync_account_from_server()
	## ci-dessus) : ce chemin de connexion (mot de passe reinitialise ailleurs, voir le commentaire
	## de login()) est un login legitime comme un autre et doit lui aussi rapatrier l'etat serveur.
	await _sync_account_from_server(current_account_id)
	index = _current_account_index()
	if index == -1:
		return false
	account = _accounts[index]

	_apply_account_to_runtime(account)
	_apply_volume_from_profile(account.get("profile", {}))
	_apply_theme_from_profile(account.get("profile", {}))
	_save_to_disk()
	account_logged_in.emit(account.get("profile", {}))
	PseudoCache.remember(trimmed_login)
	return true

## Genere hash+sel pour un mot de passe de controle parental (2026-09-05, retour utilisateur :
## "dans la fenetre de creation du jeu lorsque l'on coche controle parental, il faut proposer de
## creer un mot de passe, le mot de passe doit etre ecrit 2 fois, pas de prerequis si ce n'est de
## mettre 4 caracteres minimum" - voir WelcomePanel._on_create_pressed(), qui reutilise
## MIN_PASSWORD_LENGTH pour cette meme regle). Meme algorithme que le mot de passe de connexion
## (_hash_password ci-dessus, sel independant), mais stocke dans le PROFIL du compte (cles
## "controle_parental_password_hash"/"controle_parental_password_salt"), pas au niveau du compte
## lui-meme - coherent avec "controle_parental" (bool), deja dans le profil (voir
## SectionProfile._on_save_pressed(), qui doit preserver ces 3 cles tant qu'il n'a pas ses propres
## champs). Le mot de passe en clair n'est jamais conserve au-dela de cet appel.
func hash_parental_control_password(password: String) -> Dictionary:
	var salt := _generate_random_hex(SALT_BYTE_LENGTH)
	return {
		"hash": _hash_password(password, salt),
		"salt": salt,
	}

## Verifie [password] contre le hash/sel stockes dans le profil du compte CONNECTE (voir
## hash_parental_control_password() ci-dessus) - utilise par SectionParentalControl pour
## reverrouiller ses options a chaque ouverture (meme retour utilisateur : "si on quitte la
## fenetre on relock le controle parental et tout retour a celui-ci via l'icone controle parental
## doit redemander le pass"). Renvoie toujours false si le compte connecte n'a defini aucun mot de
## passe de controle parental (cle absente/vide - voir SectionParentalControl.refresh(), qui
## traite ce cas comme "rien a proteger" plutot que comme un verrou impossible a lever).
func verify_parental_control_password(password: String) -> bool:
	var profile := get_current_profile()
	var expected_hash: String = profile.get("controle_parental_password_hash", "")
	if expected_hash.is_empty():
		return false
	var actual_hash := _hash_password(password, String(profile.get("controle_parental_password_salt", "")))
	return actual_hash == expected_hash

## --- Limites du controle parental par classe et par matiere (2026-11-28) ---
##
## Demande de Steve : chaque classe choisit un mode parmi 4 (illimite / limite libre / par matiere /
## bloquee). "Limite libre" = l'ancien fonctionnement (un nombre de parties par jour, matieres au
## choix de l'enfant) ; "par matiere" = chaque matiere est illimitee, limitee (avec son propre
## plafond) ou bloquee ; "bloquee" = toute la classe est fermee.
##
## Stockage : profile["limites_classes"], un Dictionary par classe (cle = int de GradeLevel.Grade en
## texte, "0" a "4", car le profil passe par JSON et le serveur) :
## {"mode": String, "max": int, "matieres": {"<int de Subject en texte>": {"etat": String, "max": int}}}
## Une matiere absente de "matieres" est illimitee. Le profil est deja synchronise avec le serveur
## (voir update_current_profile), rien de plus a faire pour suivre le reglage d'un appareil a l'autre.
##
## Migration : un compte qui n'a pas encore "limites_classes" garde l'ancienne limite unique
## profile["daily_game_limit"] (si > 0) comme "limite libre" dans chaque classe - le parent retrouve
## exactement son reglage d'avant. La cle daily_game_limit est retiree au premier enregistrement.
const PARENTAL_MODE_UNLIMITED := "illimite"
const PARENTAL_MODE_FREE := "libre"
const PARENTAL_MODE_BY_SUBJECT := "matiere"
const PARENTAL_MODE_BLOCKED := "bloquee"
const SUBJECT_STATE_UNLIMITED := "illimitee"
const SUBJECT_STATE_LIMITED := "limitee"
const SUBJECT_STATE_BLOCKED := "bloquee"
## Bornes des fleches +/- de la fenetre Controle parental, et valeur proposee par defaut quand le
## parent passe une classe ou une matiere en mode limite pour la premiere fois.
const PARENTAL_LIMIT_MIN := 1
const PARENTAL_LIMIT_MAX := 50
const PARENTAL_LIMIT_DEFAULT := 10

## Reglage d'une classe pour le compte connecte, toujours complet (mode/max/matieres presents).
## Renvoie une COPIE : la modifier n'a aucun effet tant qu'on ne la repasse pas a set_all_grade_limits().
func get_grade_limits(grade: GradeLevel.Grade) -> Dictionary:
	var profile := get_current_profile()
	var all: Variant = profile.get("limites_classes")
	if all is Dictionary and (all as Dictionary).get(str(int(grade))) is Dictionary:
		return _normalize_grade_limits((all as Dictionary)[str(int(grade))])
	## Pas encore de reglage par classe : reprise de l'ancienne limite unique (voir plus haut).
	var legacy := int(profile.get("daily_game_limit", 0))
	if legacy > 0:
		return {"mode": PARENTAL_MODE_FREE, "max": legacy, "matieres": {}}
	return {"mode": PARENTAL_MODE_UNLIMITED, "max": PARENTAL_LIMIT_DEFAULT, "matieres": {}}

## Reglages des 5 classes d'un coup (cle = int de la classe en texte), pour la fenetre Controle parental.
func get_all_grade_limits() -> Dictionary:
	var result := {}
	for grade: GradeLevel.Grade in GradeLevel.Grade.values():
		result[str(int(grade))] = get_grade_limits(grade)
	return result

## Enregistre les reglages des 5 classes (meme format que get_all_grade_limits) - ne touche a aucune
## autre cle du profil, meme prudence que les autres reglages par compte.
func set_all_grade_limits(limits: Dictionary) -> void:
	var clean := {}
	for key: Variant in limits:
		if limits[key] is Dictionary:
			clean[str(key)] = _normalize_grade_limits(limits[key])
	var profile := get_current_profile()
	profile["limites_classes"] = clean
	profile.erase("daily_game_limit")
	update_current_profile(profile)
	parental_limits_changed.emit()

## Complete/corrige un reglage de classe lu depuis le profil (cle manquante, valeur hors bornes ou
## mode inconnu venant d'une ancienne version) : jamais de plantage sur un profil abime.
func _normalize_grade_limits(raw: Dictionary) -> Dictionary:
	var mode := String(raw.get("mode", PARENTAL_MODE_UNLIMITED))
	if not [PARENTAL_MODE_UNLIMITED, PARENTAL_MODE_FREE, PARENTAL_MODE_BY_SUBJECT, PARENTAL_MODE_BLOCKED].has(mode):
		mode = PARENTAL_MODE_UNLIMITED
	var subjects := {}
	var raw_subjects: Variant = raw.get("matieres", {})
	if raw_subjects is Dictionary:
		for key: Variant in raw_subjects:
			var entry: Variant = (raw_subjects as Dictionary)[key]
			if not (entry is Dictionary):
				continue
			var state := String((entry as Dictionary).get("etat", SUBJECT_STATE_UNLIMITED))
			if not [SUBJECT_STATE_UNLIMITED, SUBJECT_STATE_LIMITED, SUBJECT_STATE_BLOCKED].has(state):
				state = SUBJECT_STATE_UNLIMITED
			subjects[str(key)] = {
				"etat": state,
				"max": clampi(int((entry as Dictionary).get("max", PARENTAL_LIMIT_DEFAULT)), PARENTAL_LIMIT_MIN, PARENTAL_LIMIT_MAX),
			}
	return {
		"mode": mode,
		"max": clampi(int(raw.get("max", PARENTAL_LIMIT_DEFAULT)), PARENTAL_LIMIT_MIN, PARENTAL_LIMIT_MAX),
		"matieres": subjects,
	}

## true si la classe a une regle quelconque (tout sauf "illimite") - sert au badge de la classe.
func grade_has_parental_limit(grade: GradeLevel.Grade) -> bool:
	return String(get_grade_limits(grade).get("mode")) != PARENTAL_MODE_UNLIMITED

## Etat d'une matiere en mode "par matiere" : {"etat": String, "max": int} (illimitee par defaut).
func _subject_limit(limits: Dictionary, subject: SubjectType.Subject) -> Dictionary:
	var subjects: Dictionary = limits.get("matieres", {})
	return subjects.get(str(int(subject)), {"etat": SUBJECT_STATE_UNLIMITED, "max": PARENTAL_LIMIT_DEFAULT})

## Matieres de [available] que l'enfant ne peut PAS lancer aujourd'hui dans cette classe : bloquees,
## ou limitees et deja epuisees. Vide en mode illimite/limite libre (en limite libre seul le total
## compte, verifie par is_grade_available). Toutes en mode "bloquee".
func get_unavailable_subjects(grade: GradeLevel.Grade, available: Array[SubjectType.Subject]) -> Array[SubjectType.Subject]:
	var result: Array[SubjectType.Subject] = []
	var limits := get_grade_limits(grade)
	match String(limits.get("mode")):
		PARENTAL_MODE_BLOCKED:
			result.assign(available)
		PARENTAL_MODE_BY_SUBJECT:
			for subject in available:
				var rule := _subject_limit(limits, subject)
				var state := String(rule.get("etat"))
				if state == SUBJECT_STATE_BLOCKED:
					result.append(subject)
				elif state == SUBJECT_STATE_LIMITED and get_subject_play_count(grade, subject) >= int(rule.get("max")):
					result.append(subject)
	return result

## false si le prof de cette classe doit repondre "n'est pas disponible pour le moment" : classe
## bloquee, limite libre atteinte, ou (par matiere) plus aucune matiere de [available] jouable.
## Verifie au clic sur le prof, avant le choix de matiere (voir QuestionGiverComponent._on_interacted).
func is_grade_available(grade: GradeLevel.Grade, available: Array[SubjectType.Subject]) -> bool:
	var limits := get_grade_limits(grade)
	match String(limits.get("mode")):
		PARENTAL_MODE_BLOCKED:
			return false
		PARENTAL_MODE_FREE:
			return get_grade_play_count(grade) < int(limits.get("max"))
		PARENTAL_MODE_BY_SUBJECT:
			return get_unavailable_subjects(grade, available).size() < available.size()
	return true

## Petit resume lisible des regles, pour la section "Informations personnelles" (lecture seule) :
## ex. "CP : 10 parties par jour · CE1 : par matière · CM1 : bloquée". Vide si aucune regle.
func get_parental_limits_summary() -> String:
	var parts: Array[String] = []
	for grade: GradeLevel.Grade in GradeLevel.Grade.values():
		var limits := get_grade_limits(grade)
		var label := GradeLevel.get_label(grade)
		match String(limits.get("mode")):
			PARENTAL_MODE_FREE:
				parts.append("%s : %d parties par jour" % [label, int(limits.get("max"))])
			PARENTAL_MODE_BY_SUBJECT:
				parts.append("%s : par matière" % label)
			PARENTAL_MODE_BLOCKED:
				parts.append("%s : bloquée" % label)
	return " · ".join(parts)

## --- Volume par compte (2026-09-05) ---
##
## music_volume/sfx_volume (variables plus haut) refletent toujours la valeur COURANTE, deja
## appliquee au bus audio - ces 2 fonctions ne font qu'y ajouter la persistance dans le profil du
## compte connecte, comme les reglages du controle parental (set_all_grade_limits) plus haut. Pas d'effet si personne
## n'est connecte (update_current_profile() ne fait rien dans ce cas, voir sa garde) : SectionConfig
## (seul appelant) ne vit que dans le menu de jeu, jamais sur l'ecran d'accueil.
func _apply_volume_from_profile(profile: Dictionary) -> void:
	music_volume = float(profile.get("music_volume", DEFAULT_VOLUME))
	sfx_volume = float(profile.get("sfx_volume", DEFAULT_VOLUME))
	_set_bus_volume("Musique", music_volume)
	_set_bus_volume("Bruitages", sfx_volume)

## Remet le volume a 50/50 - appelee a la deconnexion (logout()/delete_current_account()) pour que
## l'ecran d'accueil ne conserve jamais le reglage du compte qui vient de le quitter.
func _reset_volume_to_default() -> void:
	music_volume = DEFAULT_VOLUME
	sfx_volume = DEFAULT_VOLUME
	_set_bus_volume("Musique", music_volume)
	_set_bus_volume("Bruitages", sfx_volume)

## --- Theme d'interface par compte (2026-09-06) ---
##
## Meme principe que _apply_volume_from_profile()/_reset_volume_to_default() ci-dessus : ui_theme
## reflete toujours la valeur COURANTE (celle de l'ecran d'accueil tant que personne n'est
## connecte, sinon celle du compte connecte), stockee dans profile["ui_theme"]. get() avec repli
## sur DEFAULT_UI_THEME et validation via THEMES.has() : protege contre une cle absente (compte
## cree avant ce changement, ou qui n'a jamais choisi de theme) ou invalide (theme renomme/retire
## plus tard) - evite un theme nul plutot qu'un crash dans ces deux cas.
func _apply_theme_from_profile(profile: Dictionary) -> void:
	var saved_theme: String = profile.get("ui_theme", DEFAULT_UI_THEME)
	ui_theme = saved_theme if THEMES.has(saved_theme) else DEFAULT_UI_THEME
	_apply_ui_theme()

## Remet le theme a "fete_foraine" - appelee a la deconnexion (logout()/delete_current_account())
## ET au tout premier demarrage (valeur par defaut de la variable ui_theme, jamais relue depuis le
## disque, voir _read_from_path()) pour que l'ecran d'accueil ne montre jamais le theme du dernier
## compte utilise (retour utilisateur : "pour l ecran dintro je veux que le theme de couleur soit
## fixe et ne varie pas de 'fete foraine'").
func _reset_theme_to_default() -> void:
	ui_theme = DEFAULT_UI_THEME
	_apply_ui_theme()

## --- Compteurs de parties du jour, par classe et par matiere (2026-11-28) ---
##
## Remplace l'ancien compteur unique daily_game_count/daily_game_count_date (2026-09-06). Stockage
## sur le COMPTE (pas dans "profile", qui reste identite + reglages) :
## account["parties_jour"] = {"date": "AAAA-MM-JJ", "compteurs": {"<classe>/<matiere>": n}}
## (ex. "0/3" = CP / Conjugaison). Le total d'une classe = somme de ses matieres.
##
## Remise a zero a minuit : toujours sans Timer, par simple comparaison de date a chaque lecture/
## ecriture (Time.get_date_string_from_system(), heure locale de l'appareil) - un compteur date d'un
## autre jour est traite comme vide, meme si le jeu etait ferme a minuit.
##
## Suivi d'un appareil a l'autre : voir _merge_server_play_counts (appelee apres la recuperation de
## la progression) et server/parties_du_jour_detail.sql.
func _play_counts_for_today(index: int) -> Dictionary:
	var day: Variant = _accounts[index].get("parties_jour", {})
	if not (day is Dictionary) or String((day as Dictionary).get("date", "")) != Time.get_date_string_from_system():
		return {}
	var counts: Variant = (day as Dictionary).get("compteurs", {})
	return (counts as Dictionary).duplicate() if counts is Dictionary else {}

func _play_count_key(grade: GradeLevel.Grade, subject: SubjectType.Subject) -> String:
	return "%d/%d" % [int(grade), int(subject)]

## Parties terminees aujourd'hui dans une matiere d'une classe (0 si personne n'est connecte).
func get_subject_play_count(grade: GradeLevel.Grade, subject: SubjectType.Subject) -> int:
	var index := _current_account_index()
	if index == -1:
		return 0
	return int(_play_counts_for_today(index).get(_play_count_key(grade, subject), 0))

## Parties terminees aujourd'hui dans une classe, toutes matieres confondues.
func get_grade_play_count(grade: GradeLevel.Grade) -> int:
	var index := _current_account_index()
	if index == -1:
		return 0
	var prefix := "%d/" % int(grade)
	var total := 0
	var counts := _play_counts_for_today(index)
	for key: Variant in counts:
		if String(key).begins_with(prefix):
			total += int(counts[key])
	return total

## +1 dans la matiere/classe du questionnaire qui vient de se terminer - branchee sur
## EventBus.pack_completed (voir _ready()). La classe vient de la rarete des pieces du prof
## (GradeLevel.get_grade_for_rarity), une seule rarete par classe. Ne persiste pas elle-meme :
## QuestionGiverComponent.resolve_pack() appelle save_current_account() juste apres ce signal.
func _on_pack_completed_for_daily_limit(subject: SubjectType.Subject, rarity: CardRarity.Rarity, _correct_count: int, _total_count: int, _reward: int) -> void:
	var index := _current_account_index()
	if index == -1:
		return
	var counts := _play_counts_for_today(index)
	var key := _play_count_key(GradeLevel.get_grade_for_rarity(rarity), subject)
	counts[key] = int(counts.get(key, 0)) + 1
	_accounts[index]["parties_jour"] = {"date": Time.get_date_string_from_system(), "compteurs": counts}
	## Ancien compteur unique (avant le 2026-11-28) : plus lu nulle part.
	_accounts[index].erase("daily_game_count")
	_accounts[index].erase("daily_game_count_date")

## Fusionne les compteurs du jour renvoyes par le serveur ("parties_detail_par_jour", voir
## server/parties_du_jour_detail.sql) avec ceux de l'appareil : pour chaque classe/matiere on garde
## le plus grand des deux chiffres, pour ne jamais en perdre. Sans effet si le serveur ne renvoie pas
## encore ce detail (script SQL pas encore passe) : on garde alors le compteur local tel quel.
func _merge_server_play_counts(index: int, data: Dictionary) -> void:
	var server_days: Variant = data.get("parties_detail_par_jour")
	if not (server_days is Dictionary):
		return
	var today := Time.get_date_string_from_system()
	var server_today: Variant = (server_days as Dictionary).get(today, {})
	if not (server_today is Dictionary):
		return
	var counts := _play_counts_for_today(index)
	for key: Variant in server_today:
		counts[String(key)] = maxi(int(counts.get(String(key), 0)), int((server_today as Dictionary)[key]))
	_accounts[index]["parties_jour"] = {"date": today, "compteurs": counts}

## Historique des tirages du compte connecte (2026-09-28, voir QuestionDraw) : un Dictionary par
## cle "<classe>/<matiere>" (ex. "ce2/math"), avec les questions/notions/textes deja tombes.
## Garde dans la sauvegarde locale du compte ET envoye au serveur (table tirages, voir
## server/tirages.sql) pour suivre le joueur d'un appareil a l'autre. Renvoie une COPIE.
func get_draw_state(key: String) -> Dictionary:
	var index := _current_account_index()
	if index == -1:
		return {}
	var all: Variant = _accounts[index].get("tirages", {})
	if not (all is Dictionary):
		return {}
	var state: Variant = (all as Dictionary).get(key, {})
	return (state as Dictionary).duplicate(true) if state is Dictionary else {}

## Enregistre l'historique de tirage [state] sous [key], ecrit tout de suite sur le disque (un
## tirage compte meme si le joueur quitte la serie avant la fin) puis l'envoie au serveur en tache
## de fond (voir _push_draw_states). Sans effet si personne n'est connecte.
func set_draw_state(key: String, state: Dictionary) -> void:
	var index := _current_account_index()
	if index == -1:
		return
	var all: Variant = _accounts[index].get("tirages", {})
	if not (all is Dictionary):
		all = {}
	all[key] = state
	_accounts[index]["tirages"] = all
	var pending: Array = _accounts[index].get("tirages_a_envoyer", [])
	if not pending.has(key):
		pending.append(key)
	_accounts[index]["tirages_a_envoyer"] = pending
	_save_to_disk()
	_push_draw_states(index)

## Envoie au serveur les cles de tirage en attente ("tirages_a_envoyer") de _accounts[index] - une
## requete par cle (fn_maj_tirage, etat complet). Contrairement aux evenements de progression, un
## echec ne DECONNECTE PAS le joueur (un historique de tirage en retard n'est pas une perte de
## progression) : la cle reste en attente et _on_sync_retry_timeout() retente toutes les 30 s.
## Une cle n'est retiree de l'attente que si l'etat local n'a pas change pendant l'envoi (meme
## precaution que _push_profile_to_server). Un seul envoi a la fois (_tirages_en_cours).
var _tirages_en_cours := false
func _push_draw_states(index: int) -> void:
	if _tirages_en_cours or index < 0 or index >= _accounts.size():
		return
	if (_accounts[index].get("tirages_a_envoyer", []) as Array).is_empty():
		return
	_tirages_en_cours = true
	var account_id := String(_accounts[index].get("id", ""))
	if await _ensure_server_session(index):
		var keys: Array = (_accounts[index].get("tirages_a_envoyer", []) as Array).duplicate()
		for key: Variant in keys:
			var index_now := _current_account_index()
			if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
				break # le compte connecte a change pendant l'attente reseau
			var jeton := String(_accounts[index_now].get("sync_jeton", ""))
			if jeton.is_empty():
				break
			var all: Dictionary = _accounts[index_now].get("tirages", {})
			var snapshot: Dictionary = (all.get(key, {}) as Dictionary).duplicate(true)
			var result := await ServerApi.maj_tirage(jeton, String(key), snapshot)
			if not result.get("ok", false):
				## 2026-11-08 : une cle refusee ne bloque plus les suivantes (avant, "ce2/histoire_geo",
				## refusee par le serveur, empechait l'envoi de TOUTES les autres cles du compte).
				## Elle reste en attente et sera retentee au prochain passage.
				continue
			index_now = _current_account_index()
			if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
				break
			var all_now: Dictionary = _accounts[index_now].get("tirages", {})
			if all_now.get(key, {}) == snapshot:
				(_accounts[index_now].get("tirages_a_envoyer", []) as Array).erase(key)
		_save_to_disk()
	_tirages_en_cours = false

## Signalement d'un probleme sur une question (2026-10-03, bouton BUG de QuestionPanel) : envoie
## l'id de la question au serveur (table signalements, le compte est deduit du jeton cote serveur).
## Renvoie true si le serveur a bien enregistre le signalement. Un jeton expire est renouvele une
## fois puis l'envoi retente ; pas de file d'attente persistante (le jeu exige deja d'etre en ligne,
## et le joueur voit tout de suite le message "reessaie plus tard" en cas d'echec).
func report_question(question_id: int) -> bool:
	var index := _current_account_index()
	if index == -1 or question_id <= 0:
		return false
	var account_id := String(_accounts[index].get("id", ""))
	for _attempt in 2:
		if not await _ensure_server_session(index):
			return false
		index = _current_account_index()
		if index == -1 or String(_accounts[index].get("id", "")) != account_id:
			return false # le compte connecte a change pendant l'attente reseau
		var jeton := String(_accounts[index].get("sync_jeton", ""))
		var result := await ServerApi.signaler_question(jeton, question_id)
		if result.get("ok", false):
			return true
		if result.get("message", "") != "session_expiree":
			return false
		index = _current_account_index()
		if index == -1 or String(_accounts[index].get("id", "")) != account_id:
			return false
		_accounts[index]["sync_jeton"] = "" # force un nouveau jeton au 2e essai
	return false

## Mini-jeux de la cour de recre (2026-11-25) : envoie le score d'une partie terminee ; le serveur
## ne garde que le meilleur par joueur et par jeu. Renvoie le "data" du serveur
## ({"meilleur_score", "nouveau_record"}) ou {} si l'envoi a echoue. Pas de deconnexion forcee en
## cas d'echec (un score n'est pas de la progression : rien a resynchroniser, le jeu affiche juste
## que le score n'a pas pu etre enregistre).
func submit_minigame_score(game_id: String, score: int) -> Dictionary:
	return await _call_with_server_session(func(jeton: String) -> Dictionary:
		return await ServerApi.enregistrer_score(jeton, game_id, score))

## Les 10 meilleurs joueurs d'un mini-jeu ({"top": [...], "mon_score": ...}), ou {} si echec.
func fetch_minigame_top(game_id: String) -> Dictionary:
	return await _call_with_server_session(func(jeton: String) -> Dictionary:
		return await ServerApi.top_scores(jeton, game_id))

## Appel serveur authentifie par le jeton du compte connecte, avec le meme schema que
## report_question() : un jeton expire est renouvele une fois puis l'appel retente. [appel] recoit le
## jeton et renvoie le resultat de ServerApi. Renvoie le "data" du serveur, ou {} si echec.
func _call_with_server_session(appel: Callable) -> Dictionary:
	var index := _current_account_index()
	if index == -1:
		return {}
	var account_id := String(_accounts[index].get("id", ""))
	for _attempt in 2:
		if not await _ensure_server_session(index):
			return {}
		index = _current_account_index()
		if index == -1 or String(_accounts[index].get("id", "")) != account_id:
			return {} # le compte connecte a change pendant l'attente reseau
		var jeton := String(_accounts[index].get("sync_jeton", ""))
		var result: Dictionary = await appel.call(jeton)
		if result.get("ok", false):
			var data: Variant = result.get("data", {})
			return data if data is Dictionary else {}
		if result.get("message", "") != "session_expiree":
			return {}
		index = _current_account_index()
		if index == -1 or String(_accounts[index].get("id", "")) != account_id:
			return {}
		_accounts[index]["sync_jeton"] = "" # force un nouveau jeton au 2e essai
	return {}

func _retry_draw_sync_if_needed() -> void:
	var index := _current_account_index()
	if index != -1:
		_push_draw_states(index)

## Sauvegarde la progression EN COURS (Economy/CardCollection/ChallengeTracker) dans le
## compte connecte. A appeler apres tout evenement qui doit survivre (achat, pack reussi...) - la
## sauvegarde automatique complete (evenement par evenement) reste a cabler dans ShopPanel/etc.
func save_current_account() -> void:
	var index := _current_account_index()
	if index == -1:
		return
	_accounts[index]["economy"] = Economy.serialize()
	_accounts[index]["cards"] = CardCollection.serialize()
	_accounts[index]["defis"] = ChallengeTracker.serialize()
	_accounts[index]["prof_skins"] = ProfSkins.serialize()
	_accounts[index]["classroom_decor"] = ClassroomDecor.serialize()
	_accounts[index]["classroom_music"] = ClassroomMusic.serialize()
	_save_to_disk()

## Recharge le compte connecte depuis le disque (annule les changements en memoire depuis la
## derniere sauvegarde) - utilise par le bouton "Charger" de SectionSave.
func reload_current_account() -> void:
	if current_account_id.is_empty():
		return
	var keep_id := current_account_id
	_read_from_disk()
	current_account_id = keep_id
	var index := _current_account_index()
	if index != -1:
		_apply_account_to_runtime(_accounts[index])

## Remet a zero la progression (pieces, cartes, stats) du compte connecte -
## garde le profil (nom/prenom/classe/date de naissance/pays) intact. Deja protegee par le
## portail parental (code a 8 caracteres, ParentalGateOverlay) - voir GameMenuPanel.
## _request_gate()/_on_reset_requested(), qui n'appelle cette fonction qu'apres validation du
## code. Commentaire corrige le 2026-09-05 (il disait a tort "pas encore cable" - le cablage
## existait deja via SectionSave/GameMenuPanel, verifie en lisant le vrai chemin d'appel).
func reset_current_account_progress() -> void:
	if current_account_id.is_empty():
		return
	Economy.reset()
	CardCollection.reset()
	ChallengeTracker.reset()
	ProfSkins.reset()
	ClassroomDecor.reset()
	ClassroomMusic.reset()
	save_current_account()

## Supprime entierement le compte connecte (profil + progression) et deconnecte - renvoie a
## WelcomePanel pour recreer un compte depuis zero. Deja protegee par le meme portail parental que
## reset_current_account_progress() (voir GameMenuPanel._on_delete_account_requested()) - meme
## correction de commentaire perime que ci-dessus, le 2026-09-05.
func delete_current_account() -> void:
	var index := _current_account_index()
	if index == -1:
		return
	## Instantane des identifiants AVANT de retirer le compte localement (necessaire pour tenter une
	## suppression cote serveur juste apres, voir _delete_account_on_server() plus bas - le compte
	## n'existera plus dans _accounts une fois cette fonction terminee).
	var login_snapshot := String(_accounts[index].get("login", ""))
	var mdp_hash_snapshot := String(_accounts[index].get("password_hash", ""))
	var jeton_snapshot := String(_accounts[index].get("sync_jeton", ""))
	## Oublie ce pseudo du cache local AVANT de retirer le compte (2026-09-13, retour utilisateur :
	## un pseudo supprime restait propose par l'autocompletion de WelcomePanel, mais toute tentative
	## de connexion avec echouait ensuite avec "Pseudo ou mot de passe incorrect", puisque le compte
	## n'existe plus) - voir PseudoCache.forget().
	PseudoCache.forget(login_snapshot)
	_accounts.remove_at(index)
	current_account_id = ""
	Economy.reset()
	CardCollection.reset()
	ChallengeTracker.reset()
	ProfSkins.reset()
	ClassroomDecor.reset()
	ClassroomMusic.reset()
	_reset_volume_to_default()
	_reset_theme_to_default()
	_save_to_disk()
	account_logged_out.emit()
	## Suppression cote serveur en tache de fond, best-effort (2026-09-13, retour utilisateur "la
	## suppression se fait correctement en local mais pas sur le serveur Supabase" - AUCUNE fonction
	## serveur n'existait pour ca, voir fn_supprimer_compte dans schema.sql). Volontairement PAS
	## awaited ici (meme principe que log_event()/_flush_pending_events()) : le compte est deja
	## supprime localement et l'ecran est deja revenu a WelcomePanel, la suppression serveur ne doit
	## jamais faire attendre le joueur. CHOIX UTILISATEUR (2026-09-13) : pas de file de retry
	## persistee si ca echoue (hors-ligne pile a cet instant) - la suppression passe deja par le
	## portail parental et se fait normalement en jouant en ligne, un compte orphelin cote serveur
	## dans ce cas rare est assume comme limite connue plutot que de complexifier le code pour un
	## cas jugee marginal.
	if not login_snapshot.is_empty() and not mdp_hash_snapshot.is_empty():
		_delete_account_on_server(login_snapshot, mdp_hash_snapshot, jeton_snapshot)

## Tente de supprimer [login_snapshot] cote serveur - obtient un jeton de session si besoin, meme
## logique que _ensure_server_session() mais sans dependre d'un index dans _accounts (le compte a
## deja ete retire localement quand cette fonction s'execute, voir delete_current_account()).
## Ne cree JAMAIS de compte manquant a la difference de _ensure_server_session() : un compte qui
## n'existait pas encore cote serveur n'a par definition rien a y supprimer.
func _delete_account_on_server(login_snapshot: String, mdp_hash_snapshot: String, jeton_snapshot: String) -> void:
	var jeton := jeton_snapshot
	if jeton.is_empty():
		var login_result := await ServerApi.login(login_snapshot, mdp_hash_snapshot)
		if not login_result.get("ok", false):
			return # hors-ligne, VPS injoignable, ou compte jamais synchronise (rien a supprimer alors)
		var data: Dictionary = login_result.get("data", {})
		jeton = String(data.get("jeton", ""))
	await ServerApi.supprimer_compte(jeton)

func _current_account_index() -> int:
	for i in _accounts.size():
		if String(_accounts[i].get("id", "")) == current_account_id:
			return i
	return -1

func _apply_account_to_runtime(account: Dictionary) -> void:
	Economy.deserialize(account.get("economy", {}))
	CardCollection.deserialize(account.get("cards", {}))
	ChallengeTracker.deserialize(account.get("defis", {}))
	ProfSkins.deserialize(account.get("prof_skins", {}))
	ClassroomDecor.deserialize(account.get("classroom_decor", {}))
	ClassroomMusic.deserialize(account.get("classroom_music", {}))

## --- Synchronisation serveur (2026-09-13) ---
##
## Journal d'evenements idempotent (voir server/schema.sql et project_save_sync_architecture.md en
## memoire projet) : chaque mutation de progression (gain/depense de pieces, carte debloquee, Defi
## reussi, achat/reequipement de skin de prof, deblocage/activation d'un decor ou d'une musique de
## classe) est journalisee ICI via log_event(), appelee par les points d'appel existants juste apres
## chaque mutation (voir question_giver_component.gd/question_panel.gd/shop_panel.gd) - PAS ecoutee
## via un signal (EventBus ou autre) : certains signaux d'autoload (ex. ProfSkins.skin_activated)
## sont aussi emis au CHARGEMENT d'un compte (_apply_account_to_runtime -> deserialize) pour
## rafraichir l'affichage, ce qui creerait de faux evenements a chaque connexion si on les ecoutait
## ici - l'appel explicite au point d'action reste la seule source fiable de "ceci vient vraiment de
## se produire maintenant".
##
## JAMAIS BLOQUANT AU SENS GODOT (voir ServerApi, meme principe) : aucune fonction de cette section
## ne fait planter l'appelant en cas de probleme reseau - mais depuis le chantier "synchro
## systematique" (2026-09-17, directive utilisateur explicite : "il ne peut pas y avoir d'etat hors
## ligne [...] chaque mise a jour des infos de jeu doit etre uploadee et confirmee a chaque fois, si
## la connexion internet est rompue lors d'un update on ajoute un message deconnexion du serveur et
## le jeu revient sur la page d'intro"), le jeu N'EST PLUS cense rester jouable hors-ligne : un
## evenement (ou une mise a jour de profil, voir _push_profile_to_server()) qui echoue a se faire
## confirmer force desormais une deconnexion immediate via _disconnect_due_to_server_failure(), au
## lieu de rester silencieusement dans la file locale en attendant une reconnexion. La file
## "sync_evenements"/le minuteur de _setup_sync_retry_timer() ne servent donc plus, en pratique,
## qu'a couvrir la toute petite fenetre entre la journalisation locale d'un evenement et la
## confirmation serveur qui suit aussitot (voir log_event()) - jamais plus a tolerer une vraie
## progression hors-ligne prolongee.

## Cree un minuteur qui retente periodiquement d'envoyer la file d'evenements en attente (voir le
## commentaire de SYNC_RETRY_INTERVAL_SECONDS) - filet de secours pour le cas ou le reseau revient
## sans qu'aucun nouvel evenement/connexion ne se produise entre-temps. _flush_pending_events()
## ressort immediatement si la file est vide (cas normal la plupart du temps), ce minuteur ne coute
## donc quasiment rien quand tout est deja synchronise.
##
## Sert AUSSI (2026-09-13, voir _on_sync_retry_timeout() juste en dessous) de battement de coeur de
## presence et de filet de secours pour un profil pas encore synchronise - un seul minuteur partage
## pour les 3 roles plutot que 3 Timer separes, meme principe d'autoload mince que le reste de ce
## fichier.
func _setup_sync_retry_timer() -> void:
	var timer := Timer.new()
	timer.wait_time = SYNC_RETRY_INTERVAL_SECONDS
	timer.autostart = true
	timer.timeout.connect(_on_sync_retry_timeout)
	add_child(timer)

func _on_sync_retry_timeout() -> void:
	_flush_pending_events()
	_send_session_heartbeat()
	_retry_profile_sync_if_needed()
	_retry_draw_sync_if_needed()

## "Battement de coeur" de presence (2026-09-13, chantier "conflit de connexion", voir fn_login/
## fn_pulse_session dans schema.sql) - sans effet si personne n'est connecte, hors-ligne, ou si
## aucun jeton n'est encore disponible localement (ne FORCE jamais l'obtention d'un jeton ici, voir
## _ensure_server_session() pour ca - un pulse ne fait que rafraichir une session qui existe deja).
func _send_session_heartbeat() -> void:
	var index := _current_account_index()
	if index == -1:
		return
	var jeton := String(_accounts[index].get("sync_jeton", ""))
	if jeton.is_empty():
		return
	## MODIFIE le 2026-09-20 (retour utilisateur : remplacer le delai d'attente de 90s par une
	## eviction immediate de la session precedente au login, voir fn_login dans schema.sql) : ce
	## battement de coeur ignorait jusqu'ici completement son resultat - un jeton evince par une
	## connexion ailleurs sur ce compte (fn_pulse_session repond alors "session_expiree", voir
	## schema.sql) ne deconnectait donc CET appareil qu'a la prochaine progression/synchro profil
	## (_flush_pending_events()/_push_profile_to_server(), qui verifient deja leur resultat), parfois
	## bien plus tard. Complete desormais la meme politique "aucun etat hors-ligne tolere" que ces
	## 2 fonctions (voir _disconnect_due_to_server_failure()) : la deconnexion locale suit donc
	## maintenant l'eviction serveur en au plus SYNC_RETRY_INTERVAL_SECONDS (30s), jamais plus.
	var result := await ServerApi.pulse_session(jeton)
	if not result.get("ok", false):
		_disconnect_due_to_server_failure()

## Filet de secours pour update_current_profile() (2026-09-13, meme chantier que ci-dessus) : si le
## profil du compte connecte n'a pas pu etre pousse au moment de sa modification (hors-ligne a cet
## instant), ce minuteur retente ici - meme role que _flush_pending_events() pour les evenements de
## progression, en plus simple (pas de file, juste un booleen : la derniere valeur du profil "gagne"
## de toute facon, pas besoin de rejouer un historique).
func _retry_profile_sync_if_needed() -> void:
	var index := _current_account_index()
	if index == -1:
		return
	if _accounts[index].get("profil_synchronise", true):
		return
	_push_profile_to_server(index)

## Pousse le profil de _accounts[index] vers le serveur (voir update_current_profile()/
## _retry_profile_sync_if_needed() ci-dessus) - obtient d'abord un jeton si besoin (voir
## _ensure_server_session()), jamais bloquant/sans erreur Godot en cas de souci reseau (meme
## principe que le reste de cette section). Relit l'index via _current_account_index() + comparaison
## d'id APRES chaque attente reseau (meme prudence/idiome que _do_flush() plus haut) : le compte
## connecte a pu changer entre-temps.
## Chantier "synchro systematique" (2026-09-17) : une mise a jour du profil (nom/prenom/controle
## parental/limite quotidienne...) fait partie des "infos parentales" citees explicitement par la
## directive utilisateur (voir server_connection_lost/_disconnect_due_to_server_failure ci-dessus,
## section evenements) - un echec ici force donc desormais lui aussi une deconnexion immediate,
## exactement comme _flush_pending_events(), plutot que de compter en silence sur
## _retry_profile_sync_if_needed() (minuteur de secours, devenu un filet inerte dans la pratique :
## le compte est deja deconnecte avant son prochain passage).
func _push_profile_to_server(index: int) -> void:
	var account_id := String(_accounts[index].get("id", ""))
	if not await _ensure_server_session(index):
		_disconnect_due_to_server_failure() # hors-ligne, VPS injoignable, ou session perimee
		return

	var index_now := _current_account_index()
	if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
		return # le compte connecte a change (deja deconnecte par un autre chemin) pendant l'attente reseau ci-dessus
	var jeton := String(_accounts[index_now].get("sync_jeton", ""))
	if jeton.is_empty():
		_disconnect_due_to_server_failure() # incoherence : une session vient d'etre assuree ci-dessus
		return
	var profile_snapshot: Dictionary = _accounts[index_now].get("profile", {})
	var result := await ServerApi.maj_profil(jeton, profile_snapshot)
	if not result.get("ok", false):
		_disconnect_due_to_server_failure()
		return

	index_now = _current_account_index()
	if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
		return # idem, verifie une 2e fois : cette attente reseau a pu, elle aussi, chevaucher un changement de compte
	## Ne marque "synchronise" que si le profil local n'a PAS change pendant cet appel reseau (sinon
	## la modification la plus recente, pas encore envoyee, se retrouverait marquee a tort comme a
	## jour) - comparaison par egalite de contenu plutot que par un simple flag, pour rester correct
	## meme si update_current_profile() a ete appelee (et a donc remis "profil_synchronise" a false)
	## PENDANT que cette requete etait en vol.
	if _accounts[index_now].get("profile", {}) == profile_snapshot:
		_accounts[index_now]["profil_synchronise"] = true
		_save_to_disk()

## Ajoute un evenement a la file d'attente du compte CONNECTE et tente aussitot un envoi en
## arriere-plan (voir _flush_pending_events()) - ne fait rien si personne n'est connecte, meme garde
## que save_current_account(). [event_type] doit etre une des valeurs de l'enum type_evenement de
## schema.sql (ex. "gain_piece"), [payload] son contenu associe (voir l'en-tete de
## fn_pousser_evenements dans schema.sql pour le detail attendu par type). Persiste tout de suite
## sur disque (comme save_current_account()) : un evenement ne doit jamais pouvoir se perdre entre
## le moment ou il est journalise ici et la prochaine sauvegarde "normale" faite par l'appelant,
## meme si en pratique tous les points d'appel actuels sauvegardent deja juste apres.
func log_event(event_type: String, payload: Dictionary) -> void:
	var index := _current_account_index()
	if index == -1:
		return
	var event := {
		"id": _generate_random_hex(EVENT_ID_BYTE_LENGTH),
		"type": event_type,
		"payload": payload,
		"horodatage_client": Time.get_datetime_string_from_system(true) + "Z",
	}
	var pending: Array = _accounts[index].get("sync_evenements", [])
	pending.append(event)
	_accounts[index]["sync_evenements"] = pending
	_save_to_disk()
	_flush_pending_events()

## true pendant qu'une synchro (fn_pousser_evenements) est deja en vol pour ce compte_id (cle) -
## evite d'en lancer une deuxieme en parallele pour le MEME compte (deux lots concurrents pourraient
## sinon se marcher dessus sur la meme file locale, l'un retirant des evenements pendant que l'autre
## les relit encore). Pas de probleme en revanche si deux comptes DIFFERENTS synchronisaient en
## meme temps (n'arrive de toute facon jamais dans ce jeu, un seul compte connecte a la fois) -
## Dictionary plutot qu'un simple bool pour rester correct si ce jour arrivait.
var _sync_en_cours: Dictionary = {}

## Point d'entree "tenter une synchro maintenant" - appele par log_event()/login() a chaque action
## pertinente, et par le minuteur de secours (_setup_sync_retry_timer()). Toujours sans risque a
## appeler "pour rien" (ressort immediatement si rien n'attend d'etre envoye, ou si une synchro pour
## ce compte est deja en cours) : c'est ce qui permet a tous ces points d'appel differents de
## coexister sans logique de coordination entre eux.
## [disconnect_on_failure] (2026-09-17, chantier "synchro systematique") : true par defaut (tous les
## appels EN COURS DE PARTIE - log_event()/minuteur de secours - doivent forcer une deconnexion en
## cas d'echec, voir _disconnect_due_to_server_failure()). login()/_resync_password_from_server()
## passent explicitement false via _sync_account_from_server() : un login qui echoue a pousser une
## file laissee en attente d'une PRECEDENTE session hors-ligne suit son propre repli documente
## ("continue en confiance locale", voir le commentaire de login()) - il ne s'agit pas encore d'une
## deconnexion EN COURS DE PARTIE au sens de cette directive.
func _flush_pending_events(disconnect_on_failure: bool = true) -> void:
	var index := _current_account_index()
	if index == -1:
		return
	var account_id := current_account_id
	var pending: Array = _accounts[index].get("sync_evenements", [])
	if pending.is_empty():
		return
	if _sync_en_cours.get(account_id, false):
		return
	_sync_en_cours[account_id] = true
	## BUG CORRIGE le 2026-09-16 (retour utilisateur : cartes obtenues jamais synchronisees sur le
	## serveur alors que les autres types d'evenements passaient) : [pending] est un Array GDScript
	## passe PAR REFERENCE, pas par copie. Comme l'appel reseau ci-dessous est asynchrone, la file
	## continue de grossir pendant qu'il est en vol (ex. plusieurs "carte_debloquee" journalises
	## juste apres un "depense_piece" dans la meme boucle d'achat, voir shop_panel.gd) - MAIS
	## _do_flush() compare ensuite les ids qu'il croit avoir envoyes a la file COURANTE pour savoir
	## quoi en retirer : sans copie figee ici, un evenement ajoute PENDANT cet appel reseau se
	## retrouve avec son id present dans "sent_events" (meme objet que la file live) sans avoir
	## jamais ete inclus dans le JSON reellement transmis (deja serialise avant que la boucle
	## d'achat ne continue) - il est alors marque a tort "deja synchronise" et disparait
	## silencieusement de la file, sans jamais atteindre le serveur. .duplicate() fige un
	## instantane independant au moment de l'envoi, pour que la comparaison au retour porte
	## exactement sur ce qui a ete transmis.
	var succeeded := await _do_flush(index, account_id, pending.duplicate())
	_sync_en_cours.erase(account_id)
	## BUG CORRIGE le 2026-09-17 (retour utilisateur : plus AUCUN evenement, meme les defis, ne
	## synchronisait plus) : cette relance immediate ne doit avoir lieu QUE si l'envoi precedent a
	## reussi (voir [succeeded] ci-dessus) - la premiere version rappelait _flush_pending_events()
	## inconditionnellement, y compris apres un ECHEC (hors-ligne, session perimee, ou l'autre
	## appareil deja connecte sur ce compte, voir _ensure_server_session()) : la file restait alors
	## non-vide, le garde-fou _sync_en_cours etait deja leve (erase() juste au-dessus), et l'appel se
	## relancait aussitot en boucle SERREE (sans le moindre delai) tant que l'echec persistait -
	## bombardant le serveur de tentatives au lieu de laisser le minuteur de secours (30s, voir
	## SYNC_RETRY_INTERVAL_SECONDS) reessayer plus tard. Un succes, en revanche, ne pose aucun risque
	## de boucle : la file ne peut alors etre non-vide que si de nouveaux evenements sont arrives
	## PENDANT cet envoi (voir le commentaire plus haut), donc un nombre fini de relances.
	if succeeded:
		_flush_pending_events(disconnect_on_failure)
	elif disconnect_on_failure:
		## Chantier "synchro systematique" (2026-09-17, voir le commentaire de parametre ci-dessus) :
		## un evenement de PARTIE EN COURS (gain/depense de pieces, carte, defi...) qui echoue a se
		## faire confirmer ne doit plus jamais rester silencieusement dans la file en attendant le
		## minuteur de secours - il force desormais une deconnexion immediate (voir
		## _disconnect_due_to_server_failure()) plutot que de laisser le joueur continuer a jouer sur
		## un etat que le serveur n'a pas confirme.
		_disconnect_due_to_server_failure()

## Coeur de la synchro : s'assure d'une session serveur valide (voir _ensure_server_session()) puis
## pousse [sent_events] (l'instantane de la file au moment ou _flush_pending_events() a demarre).
## Relit l'index/la file APRES chaque attente reseau plutot que de garder les references initiales :
## le joueur a pu se deconnecter, changer de compte, ou journaliser de nouveaux evenements pendant
## que cette fonction etait suspendue en attente d'une reponse HTTP (voir les gardes
## "String(...) != account_id" ci-dessous).
## Renvoie true si [sent_events] a bien ete accepte par le serveur, false sinon (hors-ligne, session
## perimee, autre appareil deja connecte sur ce compte, ou compte change pendant l'attente reseau) -
## voir _flush_pending_events(), qui n'enchaine une relance immediate que sur un true : un false ne
## doit RIEN redeclencher ici (le minuteur de secours de 30s s'en charge), pour ne pas transformer un
## echec persistant en boucle de tentatives serree (voir son commentaire, bug du 2026-09-17).
func _do_flush(index: int, account_id: String, sent_events: Array) -> bool:
	if not await _ensure_server_session(index):
		return false # hors-ligne ou VPS injoignable - _flush_pending_events() retentera plus tard
	var index_now := _current_account_index()
	if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
		return false # le compte connecte a change pendant l'attente reseau ci-dessus
	var jeton: String = _accounts[index_now].get("sync_jeton", "")
	var result := await ServerApi.pousser_evenements(jeton, sent_events)

	index_now = _current_account_index()
	if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
		return false # idem, verifie une 2e fois : cette attente reseau a pu, elle aussi, chevaucher un changement de compte

	if not result.get("ok", false):
		## "session_expiree" : le jeton est perime (>48h, voir fn_login dans schema.sql) - on l'efface
		## pour qu'_ensure_server_session() en redemande un neuf au prochain essai. Toute autre erreur
		## (reseau, ou refus serveur inattendu) : on ne touche a rien, la file entiere reste en
		## attente pour le prochain essai (le minuteur de secours s'en chargera).
		if result.get("type", "") == "serveur" and result.get("message", "") == "session_expiree":
			_accounts[index_now]["sync_jeton"] = ""
		return false

	## Le serveur a traite tout le lot envoye (accepte comme nouveau OU deja vu, voir le commentaire
	## de fn_pousser_evenements dans schema.sql - "ids_appliques" ne liste que les evenements
	## REELLEMENT nouveaux, mais un evenement "deja vu" ne doit de toute facon plus jamais etre
	## repousse) : on retire de la file COURANTE tout evenement dont l'id figurait dans [sent_events],
	## plutot que de filtrer sur "ids_appliques" - la file courante peut contenir des evenements plus
	## recents journalises PENDANT cette requete (voir log_event()), qui doivent rester.
	var sent_ids := {}
	for evt in sent_events:
		sent_ids[evt["id"]] = true
	var still_pending: Array = []
	for evt in (_accounts[index_now].get("sync_evenements", []) as Array):
		if not sent_ids.has(evt["id"]):
			still_pending.append(evt)
	_accounts[index_now]["sync_evenements"] = still_pending
	_save_to_disk()
	return true

## Wrapper fire-and-forget autour de _ensure_server_session() (2026-09-13, voir le commentaire au
## point d'appel dans create_account()) - une fonction async appelee SANS await depuis un contexte
## synchrone tourne deja en tache de fond en GDScript (meme principe que _flush_pending_events()
## appelee sans await par log_event(), ou _delete_account_on_server() par delete_current_account()),
## mais _ensure_server_session() renvoie un bool : l'appeler telle quelle comme instruction autonome
## depuis create_account() (qui n'a besoin d'aucun resultat ici) declenche un avertissement GDScript
## "valeur de retour ignoree" - ce petit wrapper qui ne renvoie rien evite juste ca proprement.
func _register_account_on_server(index: int) -> void:
	await _ensure_server_session(index)

## S'assure que _accounts[index]["sync_jeton"] contient un jeton de session valide, en obtenant un
## nouveau si necessaire (jeton absent ou efface suite a "session_expiree", voir _do_flush()).
## Renvoie false SANS lever d'erreur en cas de probleme reseau (voir le commentaire de section) -
## l'appelant retentera plus tard. Enregistre RETROACTIVEMENT le compte cote serveur si besoin (voir
## le bloc "identifiants_invalides" ci-dessous) : un compte cree AVANT ce chantier, ou jamais
## synchronise faute de reseau jusqu'ici, n'existe pas encore dans la table `comptes` - fn_creer_
## compte est idempotent sur l'id (voir schema.sql) donc rejouer cet appel plus tard, si jamais il
## avait deja reussi sans que ce client l'ait su, ne cree jamais de doublon.
func _ensure_server_session(index: int) -> bool:
	if not String(_accounts[index].get("sync_jeton", "")).is_empty():
		return true

	var account_id := String(_accounts[index].get("id", ""))
	var login_name := String(_accounts[index].get("login", ""))
	var mdp_hash := String(_accounts[index].get("password_hash", ""))
	var mdp_sel := String(_accounts[index].get("password_salt", ""))
	## Capture avant tout await, comme les 4 lignes ci-dessus : _accounts peut changer pendant
	## l'attente reseau (voir la relecture par id plus bas dans cette fonction).
	var profile_snapshot: Dictionary = _accounts[index].get("profile", {})

	var login_result := await ServerApi.login(login_name, mdp_hash)
	if not login_result.get("ok", false):
		## Refus serveur (hors-ligne, VPS injoignable, session evincee entre-temps par une connexion
		## ailleurs sur ce compte depuis le 2026-09-20 - voir fn_login dans schema.sql - ou tout
		## autre refus inattendu) : on n'interrompt PAS la partie en cours sur CET appareil (elle a
		## deja ete autorisee a demarrer par login(), voir son commentaire), juste un echec de
		## synchro comme un autre, retente au prochain _flush_pending_events()/battement de coeur -
		## LIMITE CONNUE ET ASSUMEE (voir project_save_sync_architecture.md en memoire projet).
		if login_result.get("type", "") != "serveur" or login_result.get("message", "") != "identifiants_invalides":
			return false # hors-ligne, ou refus serveur inattendu - on ne tente pas de creer/recreer dans ce cas
		## BUG CORRIGE le 2026-09-13 (chantier "connexion cross-device") : le profil n'etait jusqu'ici
		## JAMAIS transmis a la creation retroactive du compte (p_profil manquant dans cet appel,
		## repli silencieux sur le "{}" par defaut de ServerApi.creer_compte()) - `comptes.profil`
		## restait donc TOUJOURS vide cote serveur, meme pour un compte cree avec un profil complet
		## (nom/prenom/classe/controle parental...). Invisible jusqu'ici car rien ne relisait encore
		## ce profil (voir fn_login/_login_from_server, memes chantier/date).
		var create_result := await ServerApi.creer_compte(
			account_id, login_name, mdp_hash, mdp_sel, profile_snapshot
		)
		if not create_result.get("ok", false):
			return false
		login_result = await ServerApi.login(login_name, mdp_hash)
		if not login_result.get("ok", false):
			return false

	var index_now := _current_account_index()
	if index_now == -1 or String(_accounts[index_now].get("id", "")) != account_id:
		return true # le compte a change pendant l'attente reseau - la connexion a quand meme reussi, juste inutile a stocker ici
	var data: Dictionary = login_result.get("data", {})
	_accounts[index_now]["sync_jeton"] = String(data.get("jeton", ""))
	_send_connection_info(String(data.get("jeton", "")))
	return true

## --- Persistance disque ---

## Ecriture atomique (2026-09-05, avant la mise en ligne du jeu - voir project_save_sync_
## architecture.md en memoire projet) : on ecrit d'abord dans un fichier temporaire, PUIS on
## bascule sur le fichier final en un seul renommage. Avant, ce code ouvrait savegame.json
## directement en FileAccess.WRITE (qui le vide immediatement) et y ecrivait au fil de l'eau - un
## crash/fermeture brutale en plein milieu laissait un JSON tronque, et TOUS les comptes de
## l'appareil partageant ce seul fichier auraient ete perdus d'un coup. Avec un renommage, un
## crash pile a ce moment-la laisse soit l'ancien fichier intact, soit le nouveau complet, jamais
## un etat intermediaire.
##
## Copie de secours (.bak) conservee en plus, ecrasee a chaque sauvegarde reussie : sert de filet
## si le fichier principal est un jour illisible malgre tout (voir _read_from_path() plus bas, qui
## retente automatiquement sur ce .bak avant de considerer qu'il n'y a "aucune sauvegarde").
##
## DirAccess.rename_absolute()/copy_absolute() overwrite deja leur destination si elle existe
## (confirme sur docs.godotengine.org/en/stable - class_diraccess), pas besoin de la supprimer a
## la main avant. `file = null` explicite apres close() avant de renommer : voir
## godotengine/godot#73311, un ancien bug ou le ramasse-miettes n'avait pas encore libere le
## descripteur au bon moment - corrige depuis mais autant rester defensif.
func _save_to_disk() -> void:
	var data := {
		"version": SAVE_FORMAT_VERSION,
		## music_volume/sfx_volume/ui_theme ne sont PLUS ecrits ici (music_volume/sfx_volume depuis
		## le 2026-09-05, ui_theme depuis le 2026-09-06) : ce sont desormais des reglages PAR COMPTE
		## (voir profile["music_volume"]/["sfx_volume"]/["ui_theme"] et
		## _apply_volume_from_profile()/_apply_theme_from_profile() plus bas), pas un reglage
		## unique de l'appareil comme fullscreen.
		"device_settings": {
			"fullscreen": fullscreen,
		},
		"accounts": _accounts,
	}

	var tmp_path := SAVE_PATH + ".tmp"
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		push_error("SaveManager: impossible d'ecrire %s (erreur %s)" % [tmp_path, FileAccess.get_open_error()])
		return
	file.store_string(JSON.stringify(data))
	file.flush()
	file.close()
	file = null

	if FileAccess.file_exists(SAVE_PATH):
		var copy_err := DirAccess.copy_absolute(SAVE_PATH, SAVE_PATH + ".bak")
		if copy_err != OK:
			push_error("SaveManager: impossible de mettre a jour %s.bak (erreur %s)" % [SAVE_PATH, copy_err])

	var rename_err := DirAccess.rename_absolute(tmp_path, SAVE_PATH)
	if rename_err != OK:
		push_error("SaveManager: impossible de finaliser l'ecriture de %s (erreur %s)" % [SAVE_PATH, rename_err])

## Lit device_settings + accounts depuis [path] et les applique a l'etat courant. Renvoie true si
## [path] contenait un JSON exploitable, false sinon (fichier absent, illisible, ou pas un
## Dictionary) - permet a _read_from_disk() de retenter sur le .bak sans dupliquer toute la
## logique de parsing.
func _read_from_path(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var data: Dictionary = parsed
	## SAVE_FORMAT_VERSION est ecrit a chaque sauvegarde (voir _save_to_disk()) mais pas encore lu
	## ici : aucune migration de structure n'est necessaire a ce jour (voir sa definition plus
	## haut). Pas de variable locale inutilisee en attendant - le jour ou une vraie migration est
	## necessaire, lire data.get("version", 0) ici et brancher la logique avant d'appliquer
	## settings/accounts ci-dessous.
	var settings: Dictionary = data.get("device_settings", {})
	## "master_volume" (ancienne cle, volume general unique), "music_volume"/"sfx_volume" (cles
	## utilisees ici du 2026-09-04 au 2026-09-05) ET "ui_theme" (cle utilisee ici jusqu'au
	## 2026-09-06, avant que volume ET theme deviennent des reglages PAR COMPTE, voir plus haut)
	## ignorees si presentes dans une sauvegarde anterieure - meme principe que "custom_bindings"
	## plus haut : simplement pas relues, sans migration necessaire. ui_theme (variable membre)
	## reste donc a DEFAULT_UI_THEME tant que personne ne s'est connecte - _apply_theme_from_
	## profile() le remplace au login (voir login()/create_account()).
	fullscreen = bool(settings.get("fullscreen", false))
	var loaded_accounts: Array = data.get("accounts", [])
	_accounts.clear()
	for entry in loaded_accounts:
		if typeof(entry) == TYPE_DICTIONARY:
			_accounts.append(entry)
	return true

## Sans toucher a current_account_id (voir _ready() et reload_current_account(), qui gerent
## chacun cette variable differemment apres l'appel) : tente le fichier principal, puis le .bak
## en secours si le principal est absent/illisible (voir _save_to_disk()) - ne traite "aucun des
## deux fichiers exploitable" comme un vrai "aucune sauvegarde" qu'en tout dernier recours, pour
## qu'une ecriture corrompue ne se traduise jamais par une progression qui semble avoir disparu.
func _read_from_disk() -> void:
	if _read_from_path(SAVE_PATH):
		return
	if _read_from_path(SAVE_PATH + ".bak"):
		push_warning("SaveManager: %s illisible ou absent, sauvegarde restauree depuis %s.bak" % [SAVE_PATH, SAVE_PATH])
		_save_to_disk() # reecrit tout de suite un fichier principal sain a partir du secours

## Applique volume/plein ecran/theme d'interface a l'etat reel du moteur. Appelee une seule fois
## au demarrage (_ready(), avant toute connexion) : music_volume/sfx_volume valent encore
## DEFAULT_VOLUME a ce moment (voir leur declaration plus haut), donc l'ecran d'accueil demarre
## bien a 50/50 - login()/create_account() les remplacent ensuite par le reglage du compte via
## _apply_volume_from_profile().
func _apply_settings() -> void:
	_set_bus_volume("Musique", music_volume)
	_set_bus_volume("Bruitages", sfx_volume)
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	_apply_ui_theme()

## Petit utilitaire partage par _apply_settings()/preview_music_volume()/preview_sfx_volume()/
## _apply_volume_from_profile()/_reset_volume_to_default() - un volume a 0 est mis a -80 dB (silence
## effectif) plutot que de passer par linear_to_db(0.0), qui vaudrait -INF.
func _set_bus_volume(bus_name: String, value: float) -> void:
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(bus_name),
		linear_to_db(value) if value > 0.0 else -80.0)

## Diffuse le theme d'interface courant via EventBus (voir EventBus.ui_theme_changed pour le
## detail : get_tree().root.theme ne suffit pas ici a cause du CanvasLayer "UI" de park.tscn, qui
## coupe la propagation automatique). N'a d'effet que sur les panneaux deja dans l'arbre - chaque
## panneau applique aussi ce theme lui-meme a son _ready() pour le cas ou il n'existe pas encore
## au moment de cet appel (ex: tout premier chargement, avant que park.tscn soit pret).
func _apply_ui_theme() -> void:
	EventBus.ui_theme_changed.emit(THEMES.get(ui_theme, THEMES[DEFAULT_UI_THEME]))

## Change le theme d'interface du compte connecte, l'applique immediatement et persiste dans son
## profil (2026-09-06 : plus un reglage d'appareil, voir le commentaire de classe et
## _apply_theme_from_profile()/_reset_theme_to_default() plus haut) - meme mecanique que
## set_music_volume/set_sfx_volume : sans effet si personne n'est connecte (update_current_
## profile() ne fait rien dans ce cas), SectionConfig (seul appelant) ne vivant que dans le menu de
## jeu. [id] doit etre une des cles de THEMES (voir section_config.gd, qui construit ses vignettes
## a partir de THEMES.keys() plutot que de les coder en dur, pour rester coherent si un theme est
## ajoute/retire plus tard).
func set_ui_theme(id: String) -> void:
	if not THEMES.has(id):
		return
	ui_theme = id
	_apply_ui_theme()
	var profile := get_current_profile()
	profile["ui_theme"] = ui_theme
	update_current_profile(profile)

## Change un volume immediatement (retour sonore instantane) SANS ecrire sur le disque -
## utilise pendant qu'on fait glisser le curseur (voir SectionConfig). set_music_volume/
## set_sfx_volume (avec sauvegarde) sont appeles une seule fois au relachement du curseur.
func preview_music_volume(value: float) -> void:
	music_volume = clampf(value, 0.0, 1.0)
	_set_bus_volume("Musique", music_volume)

## Persiste dans le profil du compte CONNECTE (voir _apply_volume_from_profile() plus haut), pas
## dans device_settings - remplace un _save_to_disk() global depuis le 2026-09-05, le volume
## n'etant plus un reglage unique de l'appareil.
func set_music_volume(value: float) -> void:
	preview_music_volume(value)
	var profile := get_current_profile()
	profile["music_volume"] = music_volume
	update_current_profile(profile)

func preview_sfx_volume(value: float) -> void:
	sfx_volume = clampf(value, 0.0, 1.0)
	_set_bus_volume("Bruitages", sfx_volume)

func set_sfx_volume(value: float) -> void:
	preview_sfx_volume(value)
	var profile := get_current_profile()
	profile["sfx_volume"] = sfx_volume
	update_current_profile(profile)

func set_fullscreen(value: bool) -> void:
	fullscreen = value
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	## Tient a jour toute icone/case a cocher affichant ce reglage ailleurs (voir le commentaire de
	## EventBus.fullscreen_changed) - notamment les 2 nouveaux boutons "plein ecran" (ecran d'intro
	## + HUD de jeu, 2026-09-19) qui peuvent rester dans l'arbre de scene pendant qu'un autre chemin
	## (la case a cocher de SectionConfig) change ce meme reglage.
	EventBus.fullscreen_changed.emit(fullscreen)
	_save_to_disk()

