@tool
extends RefCounted
## Local styles only. No changes to editor or project theme settings.

const PATHS := {
	"package": "M12 2 2.8 7v10l9.2 5 9.2-5V7L12 2ZM3 7l9 5 9-5M12 12v10M7.5 4.5l9.1 5",
	"compiler": "m7 6-6 6 6 6m10-12 6 6-6 6M14 3l-4 18",
	"sdk": "M4 9 2 6l3-3 3 3 2-4h4l2 4 3-3 3 3-2 3 1 9-4 3H7l-4-3 1-9ZM8 11v2m8-2v2m-4-2v4m-8 2h4l1 2h6l1-2h4",
	"scons": "m12 3 10 5-10 5L2 8l10-5ZM2 12l10 5 10-5M2 16l10 5 10-5",
	"python": "M6 6V4q0-2 3-2h6q3 0 3 3v4q0 3-3 3H9q-4 0-4 4v1q-3 0-3-3v-4q0-3 3-3h7m6 11v2q0 2-3 2H9q-3 0-3-3v-4q0-3 3-3h6q4 0 4-4V7q3 0 3 3v4q0 3-3 3h-7M9 4.5h.3M15 19.5h.3",
	"check": "M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0ZM7.5 12l3 3 6-6",
	"missing": "M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0ZM8 12h8",
	"pending": "M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0ZM12 6v6l4 2",
	"offline": "M2 2l20 20M2 9q1-1 3-2m4-2q7-1 13 4M5 13q2-2 4-2m5-1 5 3M9 17q3-2 6 0m-3 3h.1",
	"tools": "M3 7h4m5 0h9M3 17h10m5 0h3M12 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0ZM18 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0Z",
	"folder": "M2 6q0-2 2-2h5l2 3h9q2 0 2 2v9q0 2-2 2H4q-2 0-2-2V6Zm0 4h20",
	"files": "M14 2H5v20h14V7l-5-5Zm0 0v6h5m-9 4-2 2.5 2 2.5m4-5 2 2.5-2 2.5",
	"log": "m4 5 7 7-7 7m9-1h8",
	"copy": "M9 9h12v12H9zM5 15H3V3h12v2",
	"play": "M6 4l13 8-13 8Z"
}

var scale := EditorInterface.get_editor_scale()
var dark := EditorInterface.get_base_control().get_theme_color("font_color", "Label").get_luminance() > 0.45
var ink := Color("edf2fc") if dark else Color("17253d")
var muted := Color("a8b5ca") if dark else Color("4b5e76")
var accent := Color("8ebaff") if dark else Color("205bb9")
var canvas := Color("161b24") if dark else Color("f4f7fb")
var layer := Color("1d2430") if dark else Color("ffffff")
var edge := Color("323d4f") if dark else Color("d3deeb")
var good := Color("65e0b2") if dark else Color("096644")
var warn := Color("ffbd80") if dark else Color("944509")
var textures := {}


func px(value: float) -> int:
	return roundi(value * scale)


func box(fill: Color, x: int, y: int, radius := 6, border := Color.TRANSPARENT) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = fill
	b.set_corner_radius_all(px(radius))
	b.content_margin_left = px(x)
	b.content_margin_right = px(x)
	b.content_margin_top = px(y)
	b.content_margin_bottom = px(y)
	if border.a > 0:
		b.border_color = border
		b.set_border_width_all(maxi(1, px(1)))
	return b


func icon(key: String, color: Color, size := 16) -> Texture2D:
	var id := key + color.to_html() + str(size)
	if not textures.has(id):
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="%s" stroke="#%s" fill="none" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.85"/></svg>' % [PATHS[key], color.to_html(false)]
		var image := Image.new()
		if image.load_svg_from_string(svg, px(size) / 24.0) != OK:
			return null
		textures[id] = ImageTexture.create_from_image(image)
	return textures[id]


func font(control: Control, size: int, color: Color, face := "") -> void:
	control.add_theme_font_size_override("font_size", px(size))
	control.add_theme_color_override("font_color", color)
	if face != "":
		control.add_theme_font_override("font", EditorInterface.get_base_control().get_theme_font(face, "EditorFonts"))


func button(control: Button, glyph := "", primary := false) -> void:
	var base := accent if primary else layer
	var label := (Color("10213e") if dark else Color.WHITE) if primary else ink
	font(control, 13, label, "bold" if primary else "")
	control.custom_minimum_size.y = px(34)
	control.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	control.add_theme_constant_override("h_separation", px(7))
	if glyph != "":
		control.icon = icon(glyph, label if primary else muted)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var fill := base
		var outline := accent if primary else edge
		var text := label
		if state == "hover":
			fill = base.lerp(ink, 0.09)
			outline = muted
		elif state == "pressed" or state == "hover_pressed":
			fill = base.darkened(0.12) if primary else canvas.lerp(accent, 0.2)
			outline = accent
		elif state == "disabled":
			fill = layer
			text = muted
			outline = edge
		control.add_theme_stylebox_override(state, box(fill, 12 if primary else 9, 5, 6, outline))
		if state != "normal":
			control.add_theme_color_override("font_" + state + "_color", text)
