## Socle des mini-jeux poses sur le plateau de jeu (2026-11-28) : Memory, Simon, Taquin, 2048 et
## 3 animaux alignes. Le decor (background_texture, plateau-ce1.webp) est dessine en premier ;
## le jeu est pense a plat dans le repere du plateau puis projete en perspective, vue de haut avec
## un angle de view_angle_deg (voir BoardPerspective). Un clic/tap se ramene au plateau avec
## _board_point().
##
## Les coins de la zone de jeu (zone creme du decor, en pixels de l'ecran 1152x648) se reglent
## dans l'inspecteur de chaque scene ; show_board_outline affiche le contour pour le calage.
class_name BoardMiniGame
extends MiniGame

const TIME_BAR_BACK_COLOR := Color(0, 0, 0, 0.15)
const TIME_BAR_OK_COLOR := Color(0.3, 0.7, 0.3)
const TIME_BAR_LOW_COLOR := Color(0.9, 0.3, 0.25)
const BOARD_SHADOW_COLOR := Color(0, 0, 0, 0.18)

@export var background_texture: Texture2D
@export var board_top_left := Vector2(284, 53)
@export var board_top_right := Vector2(871, 53)
@export var board_bottom_right := Vector2(907, 613)
@export var board_bottom_left := Vector2(248, 613)
@export_range(0.0, 60.0, 1.0) var view_angle_deg := 15.0
@export var show_board_outline := false

var _board_perspective: BoardPerspective
var _board_screen_size := Vector2.ZERO

## Perspective du plateau, recalculee si la taille de l'ecran change.
func _perspective() -> BoardPerspective:
	if _board_perspective == null or _board_screen_size != size:
		var corners: Array[Vector2] = [board_top_left, board_top_right, board_bottom_right, board_bottom_left]
		_board_perspective = BoardPerspective.new(corners, view_angle_deg, size)
		_board_screen_size = size
	return _board_perspective

func _board_size() -> Vector2:
	return _perspective().board_size

## Point ecran (clic, tap, glisser) -> point du plateau.
func _board_point(screen_point: Vector2) -> Vector2:
	return _perspective().unproject(screen_point)

## Decor (ou [fallback] si pas d'image) + contour de calage. A appeler en tete de _draw().
func _draw_board_background(fallback: Color) -> BoardPerspective:
	if background_texture:
		draw_texture_rect(background_texture, Rect2(Vector2.ZERO, size), false)
	else:
		draw_rect(Rect2(Vector2.ZERO, size), fallback)
	var board := _perspective()
	if show_board_outline:
		board.draw_outline(self)
	return board

## Barre de temps posee sur le plateau ([ratio] 0..1, rouge sous [low_ratio]).
func _draw_board_time_bar(rect: Rect2, ratio: float, low_ratio: float = 0.25) -> void:
	var board := _perspective()
	var radius := rect.size.y * 0.5
	board.draw_round_rect(self, rect, radius, TIME_BAR_BACK_COLOR)
	ratio = clampf(ratio, 0.0, 1.0)
	if ratio > 0.0:
		board.draw_round_rect(self, Rect2(rect.position, Vector2(rect.size.x * ratio, rect.size.y)), radius, TIME_BAR_LOW_COLOR if ratio < low_ratio else TIME_BAR_OK_COLOR)

## Texte pose sur le plateau : [anchor] = point du plateau (bas du texte), [width] = largeur sur le
## plateau pour l'alignement (-1 = pas de largeur). La taille suit la perspective.
func _draw_board_text(anchor: Vector2, text: String, font_size: int, color: Color, alignment: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0) -> void:
	var board := _perspective()
	var text_scale := board.scale_at(Rect2(anchor - Vector2(50, 0), Vector2(100, 1)))
	var screen := board.project(anchor)
	var screen_width := width * text_scale if width > 0.0 else -1.0
	draw_string(get_theme_default_font(), screen, text, alignment, screen_width, roundi(font_size * text_scale), color)
