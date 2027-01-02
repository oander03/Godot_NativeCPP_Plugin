@tool
extends Panel
## Shared overlay for delayed button hints and immediate dependency tooltips.

var icon_rect := TextureRect.new()
var label := Label.new()
var delay := Timer.new()
var pointer := Vector2.ZERO
var source: Button


func attach(window: Window) -> void:
	var overlay := CanvasLayer.new()
	window.add_child(overlay)
	overlay.add_child(self)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(icon_rect)
	label.theme_type_variation = "TooltipLabel"
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(label)
	delay.one_shot = true
	delay.wait_time = 0.4
	delay.timeout.connect(show_button)
	add_child(delay)
	resized.connect(reposition)
	window.focus_exited.connect(dismiss)
	window.visibility_changed.connect(dismiss)


func bind_button(button: Button) -> void:
	button.set_meta("hint", button.tooltip_text)
	button.accessibility_description = button.tooltip_text
	button.tooltip_text = ""
	button.gui_input.connect(func(event):
		if event is InputEventMouseMotion:
			pointer = button.get_global_transform_with_canvas() * event.position
			if source != button:
				dismiss()
				source = button
				delay.start()
			elif visible:
				reposition()
		elif event is InputEventMouseButton:
			dismiss()
	)
	button.mouse_exited.connect(func():
		if source == button:
			dismiss()
	)
	button.button_down.connect(dismiss)


func dismiss() -> void:
	source = null
	delay.stop()
	hide()


func show_button() -> void:
	if source and get_window().visible and source.is_visible_in_tree():
		var icon := source.icon
		if not icon:
			icon = source.get_meta("hint_icon") if source.has_meta("hint_icon") else source.get_child(0).get_child(0).texture
		display(source.get_meta("hint"), icon)


func display(text: String, icon: Texture2D) -> void:
	icon_rect.texture = icon
	icon_rect.size = icon.get_size()
	var font := label.get_theme_font("font")
	var pixels := label.get_theme_font_size("font_size")
	var natural := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x
	var width := minf(get_window().size.x * 0.8, 420 * EditorInterface.get_editor_scale())
	# Set the wrap width first. Godot 4.5 and 4.8 calculate different minimum
	# heights for a wrapped label before its first container layout.
	var padding := label.get_theme_stylebox("normal").get_minimum_size()
	label.text = text
	label.size.x = minf(ceilf(natural) + padding.x + 2, width)
	var lines := label.get_line_count()
	var spacing := label.get_theme_constant("line_spacing")
	label.size.y = padding.y + lines * label.get_line_height() + (lines - 1) * spacing
	var panel := get_theme_stylebox("panel")
	var offset := icon_rect.size.x + roundf(7 * EditorInterface.get_editor_scale())
	var height := maxf(icon_rect.size.y, label.size.y)
	icon_rect.position = panel.get_offset() + Vector2(0, floorf((height - icon_rect.size.y) / 2))
	label.position = panel.get_offset() + Vector2(offset, floorf((height - label.size.y) / 2))
	size = Vector2(offset + label.size.x, height) + panel.get_minimum_size()
	show()
	reposition()


func reposition() -> void:
	if not visible:
		return
	var scale := EditorInterface.get_editor_scale()
	var margin := Vector2.ONE * roundf(6 * scale)
	var limit := Vector2(get_window().size) - size - margin
	var pos := pointer + Vector2(14, 20) * scale
	if pos.x > limit.x and pointer.x > size.x + 20 * scale:
		pos.x = pointer.x - size.x - 14 * scale
	if pos.y > limit.y:
		pos.y = pointer.y - size.y - 10 * scale
	position = pos.min(limit).max(margin).round()
