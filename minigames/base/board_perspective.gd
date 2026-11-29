## Plateau de jeu vu de haut avec un leger angle (2026-11-28, Memory et Simon du CE1). Le jeu est
## pense "a plat" dans un repere plateau (board_size, en pixels du plateau) puis chaque point est
## projete sur l'ecran dans le trapeze du plateau dessine dans le decor (haut plus etroit que le
## bas = perspective). Projection = homographie (vraie perspective : les rangees du fond sont plus
## petites ET plus tassees), inverse disponible pour les clics/taps.
##
## Calage : les 4 coins sont ceux de la zone creme du decor plateau-ce1.webp, en pixels de l'ecran
## de reference 1152x648. board_size.y est deduit de l'angle de vue : hauteur a l'ecran / cos(angle)
## -> avec 15 deg, une carte paraît ~3,5 % plus tassee qu'a plat, comme vue un peu de biais.
##
## Dessin : rectangles arrondis projetes (polygones), images d'animaux deformees en perspective
## (decoupees en petite grille pour eviter le "pli" d'une texture affine sur 2 triangles).
class_name BoardPerspective
extends RefCounted

const REFERENCE_SIZE := Vector2(1152, 648)
const TEXTURE_SUBDIVISIONS := 4
const CORNER_SEGMENTS := 4
## En dessous de cette largeur/hauteur (pixels plateau), un rectangle n'est pas dessine.
const MIN_DRAW_SIZE := 0.5

var board_size: Vector2 = Vector2.ONE
## Coefficients de l'homographie carre unite -> ecran (a..h, i = 1) et de son inverse.
var _a: float
var _b: float
var _c: float
var _d: float
var _e: float
var _f: float
var _g: float
var _h: float
var _inv: PackedFloat64Array = PackedFloat64Array()

## [corners] = haut-gauche, haut-droit, bas-droit, bas-gauche (ecran de reference 1152x648),
## remis a l'echelle de [screen_size].
func _init(corners: Array[Vector2], view_angle_deg: float, screen_size: Vector2) -> void:
	var scale := screen_size / REFERENCE_SIZE
	var p0 := corners[0] * scale
	var p1 := corners[1] * scale
	var p2 := corners[2] * scale
	var p3 := corners[3] * scale
	var width := (p0.distance_to(p1) + p3.distance_to(p2)) * 0.5
	var height := (p0.distance_to(p3) + p1.distance_to(p2)) * 0.5 / cos(deg_to_rad(view_angle_deg))
	board_size = Vector2(width, height)
	## Carre unite -> quadrilatere quelconque (Heckbert, "Fundamentals of Texture Mapping").
	var dx1 := p1.x - p2.x
	var dx2 := p3.x - p2.x
	var dx3 := p0.x - p1.x + p2.x - p3.x
	var dy1 := p1.y - p2.y
	var dy2 := p3.y - p2.y
	var dy3 := p0.y - p1.y + p2.y - p3.y
	var den := dx1 * dy2 - dx2 * dy1
	_g = 0.0
	_h = 0.0
	if not is_zero_approx(den):
		_g = (dx3 * dy2 - dx2 * dy3) / den
		_h = (dx1 * dy3 - dx3 * dy1) / den
	_a = p1.x - p0.x + _g * p1.x
	_b = p3.x - p0.x + _h * p3.x
	_c = p0.x
	_d = p1.y - p0.y + _g * p1.y
	_e = p3.y - p0.y + _h * p3.y
	_f = p0.y
	## Inverse = matrice adjointe (le facteur commun s'annule a la division perspective).
	_inv = PackedFloat64Array([
		_e - _f * _h, _c * _h - _b, _b * _f - _c * _e,
		_f * _g - _d, _a - _c * _g, _c * _d - _a * _f,
		_d * _h - _e * _g, _b * _g - _a * _h, _a * _e - _b * _d,
	])

## Point du plateau (pixels plateau) -> point ecran.
func project(point: Vector2) -> Vector2:
	var u := point.x / board_size.x
	var v := point.y / board_size.y
	var w := _g * u + _h * v + 1.0
	return Vector2((_a * u + _b * v + _c) / w, (_d * u + _e * v + _f) / w)

## Point ecran (clic, tap) -> point du plateau.
func unproject(screen_point: Vector2) -> Vector2:
	var x := screen_point.x
	var y := screen_point.y
	var w := _inv[6] * x + _inv[7] * y + _inv[8]
	var u := (_inv[0] * x + _inv[1] * y + _inv[2]) / w
	var v := (_inv[3] * x + _inv[4] * y + _inv[5]) / w
	return Vector2(u * board_size.x, v * board_size.y)

func project_points(points: PackedVector2Array, screen_offset: Vector2 = Vector2.ZERO) -> PackedVector2Array:
	var projected := PackedVector2Array()
	projected.resize(points.size())
	for i in points.size():
		projected[i] = project(points[i]) + screen_offset
	return projected

## Echelle locale (ecran / plateau) au centre de [rect] : sert a dimensionner un texte pose dessus.
func scale_at(rect: Rect2) -> float:
	var center := rect.get_center()
	return project(center + Vector2(rect.size.x * 0.5, 0)).distance_to(project(center - Vector2(rect.size.x * 0.5, 0))) / maxf(rect.size.x, 0.001)

## Contour d'un rectangle arrondi, dans le repere plateau.
static func rounded_rect_points(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var points := PackedVector2Array()
	var centers := [
		rect.position + Vector2(rect.size.x - r, r),
		rect.end - Vector2(r, r),
		rect.position + Vector2(r, rect.size.y - r),
		rect.position + Vector2(r, r),
	]
	for corner in 4:
		var start_angle := -PI * 0.5 + corner * PI * 0.5
		for step in CORNER_SEGMENTS + 1:
			var angle := start_angle + PI * 0.5 * float(step) / CORNER_SEGMENTS
			points.append((centers[corner] as Vector2) + Vector2(cos(angle), sin(angle)) * r)
	return points

## Rectangle arrondi pose sur le plateau. [screen_offset] decale tout a l'ecran (ombre, epaisseur,
## carte soulevee).
## Rien n'est dessine si le rectangle est trop fin (carte du Memory a mi-retournement, barre de temps
## a 0) : un polygone plat fait echouer la triangulation ("Invalid polygon data") a chaque image.
func draw_round_rect(canvas: CanvasItem, rect: Rect2, radius: float, fill: Color, border: Color = Color.TRANSPARENT, border_width: float = 0.0, screen_offset: Vector2 = Vector2.ZERO) -> void:
	var abs_rect := rect.abs()
	if abs_rect.size.x < MIN_DRAW_SIZE or abs_rect.size.y < MIN_DRAW_SIZE:
		return
	var points := _without_duplicates(project_points(rounded_rect_points(abs_rect, radius), screen_offset))
	if points.size() < 3 or not (absf(_polygon_area(points)) >= 1.0):
		return
	canvas.draw_colored_polygon(points, fill)
	if border_width > 0.0 and border.a > 0.0:
		points.append(points[0])
		canvas.draw_polyline(points, border, border_width, true)

## Retire les points consecutifs confondus (ex. cercle : rayon = demi-taille -> cotes droits de
## longueur nulle, la fin d'un coin = le debut du suivant), que la triangulation refuse.
static func _without_duplicates(points: PackedVector2Array) -> PackedVector2Array:
	var cleaned := PackedVector2Array()
	for point in points:
		if cleaned.is_empty() or not cleaned[cleaned.size() - 1].is_equal_approx(point):
			cleaned.append(point)
	while cleaned.size() > 1 and cleaned[0].is_equal_approx(cleaned[cleaned.size() - 1]):
		cleaned.remove_at(cleaned.size() - 1)
	return cleaned

## Image posee a plat sur le plateau dans [rect], deformee en perspective. [uv_rect] = partie de
## l'image a afficher (0..1), par ex. un morceau pour le Taquin.
func draw_texture(canvas: CanvasItem, texture: Texture2D, rect: Rect2, modulate: Color = Color.WHITE, screen_offset: Vector2 = Vector2.ZERO, uv_rect: Rect2 = Rect2(0, 0, 1, 1)) -> void:
	if absf(rect.size.x) < MIN_DRAW_SIZE or absf(rect.size.y) < MIN_DRAW_SIZE:
		return
	var n := TEXTURE_SUBDIVISIONS
	var cell := rect.size / n
	for row in n:
		for col in n:
			var uv0 := uv_rect.position + uv_rect.size * Vector2(col, row) / n
			var uv1 := uv_rect.position + uv_rect.size * Vector2(col + 1, row + 1) / n
			var top_left := rect.position + Vector2(col, row) * cell
			var points := PackedVector2Array([
				project(top_left) + screen_offset,
				project(top_left + Vector2(cell.x, 0)) + screen_offset,
				project(top_left + cell) + screen_offset,
				project(top_left + Vector2(0, cell.y)) + screen_offset,
			])
			## Morceau trop petit a l'ecran (< 1 px2, ex. carte du Memory presque de profil) : la
			## triangulation echouerait. "not (>=)" ecarte aussi un eventuel NaN.
			if not (absf(_polygon_area(points)) >= 1.0):
				continue
			var uvs := PackedVector2Array([uv0, Vector2(uv1.x, uv0.y), uv1, Vector2(uv0.x, uv1.y)])
			canvas.draw_colored_polygon(points, modulate, uvs, texture)

## Aire signee d'un polygone (formule du lacet), en pixels ecran.
static func _polygon_area(points: PackedVector2Array) -> float:
	var area := 0.0
	for i in points.size():
		area += points[i].cross(points[(i + 1) % points.size()])
	return area * 0.5

## Contour du plateau (aide au calage des coins dans l'inspecteur).
func draw_outline(canvas: CanvasItem, color: Color = Color.RED) -> void:
	var points := project_points(PackedVector2Array([Vector2.ZERO, Vector2(board_size.x, 0), board_size, Vector2(0, board_size.y), Vector2.ZERO]))
	canvas.draw_polyline(points, color, 3.0)
