extends VBoxContainer

signal summary(text: String, pending: bool)
signal status(text: String, failed: bool)

const Service := preload("res://scripts/ui/services/differential_tuner_catalog_service.gd")
const Catalog := preload("res://scripts/rally/rally_differential_catalog.gd")
var store := Service.new()
var sim: FordRallyVehicleSimulation
var axle := ""
var history_open := false
var editors := {}
var mode: OptionButton
var error := ""


func reload(vehicle: FordRallyVehicleSimulation) -> void:
	sim = vehicle
	error = store.load_vehicle(sim) if sim != null else "Sin vehículo activo"
	if not store.routes.has(axle) and not store.routes.is_empty():
		axle = store.routes.keys()[0]
	render()


func update_summary() -> void:
	if not error.is_empty():
		summary.emit(error, false)
		return
	var dirty := store.blocks(store.original) != store.draft
	summary.emit("%s  ·  %s  ·  %s" % [store.profile, "Histórico" if store.historic else "Moderno",
		"Cambios pendientes" if dirty else "Perfil guardado"], dirty)


func apply(vehicle: FordRallyVehicleSimulation) -> void:
	if not error.is_empty() or vehicle != sim:
		status.emit("Vuelve a abrir F8 para cargar el vehículo.", true)
		return
	var result := store.save(vehicle)
	if result.is_empty():
		reload(vehicle)
		status.emit("Diferencial guardado y aplicado en vivo.", false)
	else:
		status.emit(result, true)


func caption(parent: Control, title: String, highlighted := false) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_override("font", RallyUITheme.FONT_MEDIUM)
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", RallyUITheme.ACCENT_RALLY if highlighted else RallyUITheme.TEXT_PRIMARY)
	parent.add_child(label)
	return label


func action(parent: Control, title: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = title
	RallyUITheme.style_chrome_button(button, 12, 12, 6)
	button.pressed.connect(callback)
	parent.add_child(button)


func render() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	editors.clear()
	update_summary()
	if not error.is_empty():
		caption(self, error)
		return
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 12)
	add_child(bar)
	var picker := OptionButton.new()
	bar.add_child(picker)
	for side in store.routes:
		picker.add_item("Delantero" if side == "front" else "Trasero")
	picker.select(store.routes.keys().find(axle))
	picker.disabled = store.routes.size() == 1
	picker.item_selected.connect(func(i: int) -> void:
		axle = store.routes.keys()[i]
		render()
	)
	var key: String = store.routes[axle]
	var block: Dictionary = store.draft[key]
	var base: Dictionary = store.validate(sim, store.original).values[axle + "_differential"]
	var chosen := store.validate(sim, store.candidate())
	if not chosen.ok:
		caption(self, chosen.error)
		return
	var current: Dictionary = chosen.values[axle + "_differential"]
	var active := sim.powertrain_model._current_differential_numbers(axle)
	mode = OptionButton.new()
	bar.add_child(mode)
	mode.add_item("Abierto")
	if store.historic:
		mode.add_item("Elegir preset histórico")
		mode.set_item_disabled(1, true)
		mode.select(0 if current.type == "open" else 1)
		for item in Catalog.list_for_profile(store.profile):
			var resolved := store.preset(axle, item.id, base)
			if resolved.is_empty():
				continue
			mode.add_item(item.get("label", item.id))
			mode.set_item_metadata(mode.item_count - 1, resolved)
			if resolved == block:
				mode.select(mode.item_count - 1)
	else:
		mode.add_item("LSD de discos")
		mode.select(0 if current.type == "open" else 1)
	mode.item_selected.connect(func(i: int) -> void:
		if i > 1:
			store.draft[key] = mode.get_item_metadata(i)
		else:
			block.type = "open" if i == 0 else "clutch_lsd"
			block.preset_id = ""
			if i == 1 and current.type == "open":
				if base.type != "open":
					store.draft[key] = store.original.powertrain[key].duplicate(true)
					render()
					return
				block.clutch_friction_coefficient = 0.1
				block.coast_friction_coefficient = 0.1
				if current.clutches < 2:
					block.clutches = 4.0
		render()
	)
	caption(bar, "En pista · " + ("Abierto" if active.type == "open" else "LSD"))
	action(bar, "Historial", func() -> void:
		history_open = not history_open
		render()
	)
	if history_open:
		build_history()
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.follow_focus = true
	add_child(scroll)
	var table := VBoxContainer.new()
	table.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(table)
	var group := ""
	for spec in store.specs:
		if group != spec.group:
			group = spec.group
			var header := HBoxContainer.new()
			table.add_child(header)
			caption(header, group, true).size_flags_horizontal = SIZE_EXPAND_FILL
			for title in ["Guardado", "En pista", "Nuevo"]:
				caption(header, title, true).custom_minimum_size.x = 150
		var row := HBoxContainer.new()
		table.add_child(row)
		var label := caption(row, spec.label)
		label.size_flags_horizontal = SIZE_EXPAND_FILL
		label.tooltip_text = spec.description
		for value in [base[spec.field], active["gain" if spec.field == "ramp_gain" else spec.field]]:
			caption(row, str(value) + " " + spec.unit).custom_minimum_size.x = 150
		var spin := SpinBox.new()
		spin.custom_minimum_size.x = 150
		spin.min_value = minf(spec.min, current[spec.field])
		spin.max_value = maxf(spec.max, current[spec.field])
		spin.step = spec.step
		spin.value = current[spec.field]
		spin.suffix = spec.unit
		spin.editable = not store.historic and current.type != "open"
		spin.tooltip_text = "%s [%s … %s]" % [spec.description, spec.min, spec.max]
		spin.value_changed.connect(edit.bind(spec, base, key))
		mark_change(spin, base[spec.field])
		row.add_child(spin)
		editors[spec.id] = spin


func mark_change(spin: SpinBox, saved: float) -> void:
	var changed := not is_equal_approx(spin.value, saved)
	spin.get_line_edit().add_theme_color_override("font_color", RallyUITheme.ACCENT_RALLY if changed else RallyUITheme.TEXT_PRIMARY)


func edit(value: float, spec: Dictionary, base: Dictionary, key: String) -> void:
	var block: Dictionary = store.draft[key]
	var old: Dictionary = store.original.powertrain[key]
	if is_equal_approx(value, base[spec.field]):
		if old.has(spec.id):
			block[spec.id] = old[spec.id]
		else:
			block.erase(spec.id)
	else:
		block[spec.id] = value
	mark_change(editors[spec.id], base[spec.field])
	var comparison := block.duplicate()
	comparison.erase("preset_id")
	var initial := old.duplicate()
	initial.erase("preset_id")
	if spec.id == "pressure_tau_s" and not block.has("release_tau_s"):
		editors.release_tau_s.set_value_no_signal(value)
		mark_change(editors.release_tau_s, base.release_tau)
	if comparison == initial:
		store.draft[key] = old.duplicate(true)
	else:
		block.preset_id = ""
	update_summary()


func build_history() -> void:
	var bar := HBoxContainer.new()
	add_child(bar)
	var list := OptionButton.new()
	list.fit_to_longest_item = false
	list.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.add_child(list)
	for entry in store.history:
		list.add_item(str(entry.label).left(75))
		list.get_popup().set_item_tooltip(list.item_count - 1, entry.label)
	action(bar, "Crear copia", func() -> void:
		if store.original != Service.IO.read_json_dict(store.source):
			status.emit("El archivo cambió. Recarga el perfil.", true)
		elif store.snapshot("Manual"):
			render()
		else:
			status.emit("Error al crear la copia.", true)
	)
	if list.item_count:
		action(bar, "Cargar copia", func() -> void:
			var previous := store.draft
			if not store.load_snapshot(list.selected) or not store.validate(sim, store.candidate()).ok:
				store.draft = previous
				status.emit("Copia incompatible.", true)
				return
			render()
			status.emit("Copia cargada. Aplica y guarda para restaurarla.", false)
		)
