shader_type canvas_item;

// Fond de GameMenuPanel (2026-08-25) : floute ce qu'il y a derriere puis applique une teinte
// plate ("mono", plus de degrade) par dessus - remplace le degrade noir 80%->20% utilise dans la
// toute premiere version (retour utilisateur : "la bande transparente devient mono 10% et
// floutage de l'image arriere 20%"). Applique initialement seulement sur la bande d'icones
// (IconDock), puis etendu a tout l'ecran le meme jour (retour utilisateur : "applique la flou sur
// toute la fenetre quand le menu est actif") - voir le node BlurBG en enfant direct de
// GameMenuPanel (derriere Panel et IconDock) dans game_menu_panel.tscn, plus de BlurBG local a
// IconDock (redondant).
//
// Technique du flou (reecrite le 2026-12-21) : moyenne ponderee de 13 lectures de l'ecran en
// taille reelle (LOD 0) - un point central + 2 anneaux de 6 points autour. Remplace l'ancienne
// technique (textureLod sur les mipmaps de l'ecran, filter_nearest_mipmap) : sur Safari iOS
// (WebGL), la generation de ces mipmaps par Godot echoue par moments -> fond derriere les
// fenetres PNJ tantot net (pas de mipmaps), tantot noir (mipmaps vides). Lire le niveau 0 ne
// depend plus de cette generation. filter_linear : chaque lecture lisse deja 2x2 pixels.
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

// Force du flou. Meme nom et meme echelle qu'avant (ancien "niveau de mipmap", 0 = net) pour ne
// toucher a aucune scene : le rayon des anneaux vaut 2^blur_amount pixels environ, ce qui imite
// la largeur de flou d'un niveau de mipmap equivalent (2.0 -> anneaux a 3 et 6 pixels).
uniform float blur_amount : hint_range(0.0, 8.0) = 2.0;

// Teinte plate appliquee par dessus le flou (noir a 10% par defaut, "mono 10%").
uniform vec4 tint_color : source_color = vec4(0.0, 0.0, 0.0, 0.1);

void fragment() {
	float radius = 0.75 * exp2(blur_amount);
	vec2 step_px = SCREEN_PIXEL_SIZE * radius;
	vec3 sum = textureLod(screen_texture, SCREEN_UV, 0.0).rgb * 0.2;
	for (int i = 0; i < 6; i++) {
		float a = float(i) * 1.0471976; // 60 degres
		vec2 inner = vec2(cos(a), sin(a));
		vec2 outer = vec2(cos(a + 0.5235988), sin(a + 0.5235988)) * 2.0; // decale de 30 degres
		sum += textureLod(screen_texture, SCREEN_UV + inner * step_px, 0.0).rgb * 0.08;
		sum += textureLod(screen_texture, SCREEN_UV + outer * step_px, 0.0).rgb * 0.0533333;
	}
	COLOR.rgb = mix(sum, tint_color.rgb, tint_color.a);
	COLOR.a = 1.0;
}
