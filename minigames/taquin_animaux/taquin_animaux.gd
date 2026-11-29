## Mini-jeu du CM1 n°2 : Taquin des animaux (2026-11-25, propose par John). Une image d'animal
## de la collection CM1 est decoupee en cases, melangees ; une case est vide. Toucher une case
## voisine de la case vide la fait glisser. Il faut reconstituer l'image (modele a droite) avant
## la fin du temps. Chaque case porte un petit numero pour aider.
##
## Progression : 3x3, puis 4x4, puis 5x5 (qui se repete ensuite avec 15 % de temps en moins).
## Points par image reconstituee : 10 x taille de la grille + la moitie des secondes restantes.
## Partie finie quand le temps est ecoule.
##
## Le melange part de l'image resolue et fait des deplacements valides au hasard : chaque
## grille est donc toujours faisable.
##
## Plateau (2026-11-28) : pose sur le decor plateau-ce1.webp, vu de haut a 15 deg (BoardMiniGame).
## Tout est dans le repere du plateau : grille a gauche, modele + compteurs dans la colonne de
## droite (avant a droite de l'ecran, ou ils tomberaient sur les cartes dessinees du decor).
class_name TaquinAnimaux
extends BoardMiniGame

const GAME_ID := "taquin_animaux"
const TITLE := "Taquin des animaux"
const RULES := "Fais glisser les cases en touchant celles qui sont à côté de la case vide, pour reconstituer l'image de l'animal avant la fin du temps. Le modèle est à droite !"

const SIZES := [3, 4, 5]
const SECONDS_BY_SIZE := {3: 120.0, 4: 240.0, 5: 360.0}
const TIME_FACTOR_AFTER_LAST_SIZE := 0.85
const SHUFFLE_MOVES_PER_CELL := 20
const SLIDE_SPEED := 2000.0
const NEXT_PUZZLE_DELAY := 1.2
## Mise en page dans le repere du plateau (~623 x 581).
const BOARD_MARGIN := 22.0
const TIME_BAR_TOP := 26.0
const TIME_BAR_HEIGHT := 14.0
const PLAY_TOP := 58.0
const GRID_SIDE := 410.0
const FRAME := 8.0
const COLUMN_GAP := 20.0
const TILE_EDGE := Vector2(0, 3) ## epaisseur des pieces a l'ecran
const SHADOW_OFFSET := Vector2(0, 7)

const BACKGROUND_COLOR := Color(0.95, 0.92, 0.98)
const BOARD_COLOR := Color(0.3, 0.25, 0.35)
const TILE_COLOR := Color(1.0, 0.97, 0.9)
const INK_COLOR := Color(0.478431, 0.290196, 0.168627)

var _playing: bool = false
var _score: int = 0
var _puzzle_index: int = 0
var _n: int = 3
var _board: Array[int] = [] ## case -> numero de la piece (n*n - 1 = vide)
var _visual: Array[Vector2] = [] ## piece -> position affichee (glisse vers sa case)
var _moves: int = 0
var _time_left: float = 0.0
var _round_time: float = 1.0
var _next_timer: float = 0.0
var _texture: Texture2D = null
var _region: Rect2 = Rect2()
var _textures: Array[Texture2D] = []

@onready var _hud: MiniGameHud = $Hud

func _ready() -> void:
	## Enfant d'un CanvasLayer : le theme choisi ne descend pas tout seul (meme cas que BackpackMenu).
	theme = SaveManager.THEMES[SaveManager.ui_theme]
	_textures = MiniGame.get_grade_textures(grade)
	_hud.setup(GAME_ID, TITLE, RULES, grade)
	_hud.play_pressed.connect(_start_game)
	_hud.quit_pressed.connect(_close)

func _start_game() -> void:
	_score = 0
	_puzzle_index = 0
	_playing = true
	_hud.start_play(0)
	_start_puzzle()

func _start_puzzle() -> void:
	_n = SIZES[mini(_puzzle_index, SIZES.size() - 1)]
	var extra := maxi(0, _puzzle_index - (SIZES.size() - 1))
	_round_time = float(SECONDS_BY_SIZE[_n]) * pow(TIME_FACTOR_AFTER_LAST_SIZE, extra)
	_time_left = _round_time
	_moves = 0
	_next_timer = 0.0
	_texture = _textures.pick_random() if not _textures.is_empty() else null
	if _texture:
		## Carre centre dans l'image (portrait) de l'animal.
		var texture_size := _texture.get_size()
		var side := minf(texture_size.x, texture_size.y)
		_region = Rect2((texture_size - Vector2(side, side)) * 0.5, Vector2(side, side))
	_board.clear()
	for i in _n * _n:
		_board.append(i)
	_shuffle()
	_visual.clear()
	_visual.resize(_n * _n)
	for cell in _board.size():
		_visual[_board[cell]] = _cell_position(cell)

func _shuffle() -> void:
	var empty := _board.find(_n * _n - 1)
	var previous := -1
	for _move_index in _n * _n * SHUFFLE_MOVES_PER_CELL:
		var options := _neighbours(empty)
		options.erase(previous)
		var cell: int = options.pick_random()
		_board[empty] = _board[cell]
		_board[cell] = _n * _n - 1
		previous = empty
		empty = cell
	if _is_solved():
		_shuffle()

func _neighbours(cell: int) -> Array[int]:
	var result: Array[int] = []
	var col := cell % _n
	var row := floori(float(cell) / float(_n))
	if col > 0:
		result.append(cell - 1)
	if col < _n - 1:
		result.append(cell + 1)
	if row > 0:
		result.append(cell - _n)
	if row < _n - 1:
		result.append(cell + _n)
	return result

func _is_solved() -> bool:
	for i in _board.size():
		if _board[i] != i:
			return false
	return true

## Grille de jeu (carree) dans le repere du plateau.
func _grid_rect() -> Rect2:
	var board_size := _board_size()
	var available := board_size.y - PLAY_TOP - BOARD_MARGIN
	var side := minf(GRID_SIDE, available)
	return Rect2(BOARD_MARGIN + FRAME, PLAY_TOP + (available - side) * 0.5, side, side)

## Colonne de droite (modele, coups, taille de grille).
func _column_rect() -> Rect2:
	var grid := _grid_rect()
	var left := grid.end.x + FRAME + COLUMN_GAP
	return Rect2(left, grid.position.y, _board_size().x - BOARD_MARGIN - left, grid.size.y)

func _tile_size() -> float:
	return _grid_rect().size.x / _n

func _cell_position(cell: int) -> Vector2:
	var col := cell % _n
	var row := floori(float(cell) / float(_n))
	return _grid_rect().position + Vector2(col, row) * _tile_size()

func _end_game() -> void:
	_playing = false
	_hud.show_game_over(_score, "Temps écoulé !")

func _close() -> void:
	closed.emit()

func _gui_input(event: InputEvent) -> void:
	if not _playing or _next_timer > 0.0:
		return
	var button := event as InputEventMouseButton
	if button == null or button.button_index != MOUSE_BUTTON_LEFT or not button.pressed:
		return
	var grid := _grid_rect()
	var point := _board_point(button.position)
	if not grid.has_point(point):
		return
	accept_event()
	var local := (point - grid.position) / _tile_size()
	var cell := mini(floori(local.y), _n - 1) * _n + mini(floori(local.x), _n - 1)
	var empty := _board.find(_n * _n - 1)
	if not _neighbours(empty).has(cell):
		return
	_board[empty] = _board[cell]
	_board[cell] = _n * _n - 1
	_moves += 1
	SoundManager.play(SoundManager.Sfx.CLICK)
	if _is_solved():
		var points := 10 * _n + int(_time_left * 0.5)
		_score += points
		_hud.set_score(_score)
		SoundManager.play(SoundManager.Sfx.PACK_REWARD)
		_puzzle_index += 1
		_next_timer = NEXT_PUZZLE_DELAY

func _process(delta: float) -> void:
	for cell in _board.size():
		var piece := _board[cell]
		_visual[piece] = _visual[piece].move_toward(_cell_position(cell), SLIDE_SPEED * delta)
	if _playing:
		if _next_timer > 0.0:
			_next_timer -= delta
			if _next_timer <= 0.0:
				_start_puzzle()
		else:
			_time_left -= delta
			if _time_left <= 0.0:
				_time_left = 0.0
				_end_game()
	queue_redraw()

func _draw() -> void:
	var board := _draw_board_background(BACKGROUND_COLOR)
	if _board.is_empty():
		return
	var board_size := _board_size()
	_draw_board_time_bar(Rect2(BOARD_MARGIN, TIME_BAR_TOP, board_size.x - 2.0 * BOARD_MARGIN, TIME_BAR_HEIGHT), _time_left / _round_time)
	## Cadre de la grille, avec ombre et epaisseur.
	var grid := _grid_rect()
	var frame := grid.grow(FRAME)
	board.draw_round_rect(self, frame, 10.0, BOARD_SHADOW_COLOR, Color.TRANSPARENT, 0.0, SHADOW_OFFSET)
	board.draw_round_rect(self, frame, 10.0, BOARD_COLOR.darkened(0.3), Color.TRANSPARENT, 0.0, Vector2(0, 4))
	board.draw_round_rect(self, frame, 10.0, BOARD_COLOR)
	var tile := _tile_size()
	var solved := _next_timer > 0.0
	for piece in _board.size():
		if piece == _n * _n - 1 and not solved:
			continue ## case vide (affichee une fois l'image reconstituee)
		var rect := Rect2(_visual[piece], Vector2(tile, tile)).grow(-2.0)
		board.draw_round_rect(self, rect, 4.0, TILE_COLOR.darkened(0.35), Color.TRANSPARENT, 0.0, TILE_EDGE)
		board.draw_round_rect(self, rect, 4.0, TILE_COLOR)
		if _texture:
			var piece_col := piece % _n
			var piece_row := floori(float(piece) / float(_n))
			var part := _region.size / _n
			var source := Rect2(_region.position + Vector2(piece_col, piece_row) * part, part)
			board.draw_texture(self, _texture, rect, Color.WHITE, Vector2.ZERO, _uv_rect(source))
		if not solved:
			_draw_board_text(rect.position + Vector2(5, 18), str(piece + 1), 16, INK_COLOR)
	## Modele et compteur de coups, dans la colonne de droite.
	var column := _column_rect()
	_draw_board_text(column.position + Vector2(0, 20), "Modèle", 22, INK_COLOR, HORIZONTAL_ALIGNMENT_CENTER, column.size.x)
	var preview := Rect2(column.position + Vector2(0, 34), Vector2(column.size.x, column.size.x))
	board.draw_round_rect(self, preview.grow(4.0), 6.0, BOARD_SHADOW_COLOR, Color.TRANSPARENT, 0.0, SHADOW_OFFSET)
	board.draw_round_rect(self, preview.grow(4.0), 6.0, BOARD_COLOR)
	board.draw_round_rect(self, preview, 4.0, TILE_COLOR)
	if _texture:
		board.draw_texture(self, _texture, preview, Color.WHITE, Vector2.ZERO, _uv_rect(_region))
	_draw_board_text(Vector2(column.position.x, preview.end.y + 44.0), "Coups : %d" % _moves, 20, INK_COLOR, HORIZONTAL_ALIGNMENT_CENTER, column.size.x)
	_draw_board_text(Vector2(column.position.x, preview.end.y + 76.0), "Grille %d x %d" % [_n, _n], 20, INK_COLOR, HORIZONTAL_ALIGNMENT_CENTER, column.size.x)

## Zone de l'image (en pixels) -> coordonnees 0..1 pour BoardPerspective.draw_texture.
func _uv_rect(region: Rect2) -> Rect2:
	var texture_size := _texture.get_size()
	return Rect2(region.position / texture_size, region.size / texture_size)
