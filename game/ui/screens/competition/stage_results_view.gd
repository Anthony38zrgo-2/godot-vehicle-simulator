class_name StageResultsView
extends VBoxContainer
## Stage completion hero summary cards composed from UIStatCard.

const _Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")
const _StatCardScript := preload("res://ui/molecules/ui_stat_card.gd")
const _I18n := preload("res://scripts/ui/services/ui_localization_service.gd")


func populate_stage_cards(target_vbox: VBoxContainer, state: Dictionary, clock_cb: Callable) -> void:
	for child in target_vbox.get_children():
		child.queue_free()

	var rows: Array = state.get("rows", [])
	var player_row: Dictionary = {}
	var best_stage_ms: int = 999999999
	var total_classified := 0

	for r: Dictionary in rows:
		if bool(r.get("player", false)):
			player_row = r
		var s_ms = r.get("stage_ms")
		if s_ms != null and int(s_ms) > 0 and not bool(r.get("retired", false)):
			total_classified += 1
			if int(s_ms) < best_stage_ms:
				best_stage_ms = int(s_ms)

	var retired := bool(player_row.get("retired", false))
	var player_stage_ms = player_row.get("stage_ms")
	var player_total_ms = player_row.get("total_ms")
	var player_pos := int(player_row.get("position", 0))
	var penalty_ms := int(player_row.get("penalty_ms", 0))

	var c_gold := _Tokens.get_color("accent_rally")
	var c_gold_hi := _Tokens.get_color("text_gold_soft")
	var c_info := _Tokens.get_color("status_info")
	var c_danger := _Tokens.get_color("status_danger")
	var c_success := _Tokens.get_color("status_success")
	var c_text := _Tokens.get_color("text_primary")
	var c_dim := _Tokens.get_color("text_muted")
	var c_silver := _Tokens.get_color("podium_silver")
	var c_bronze := _Tokens.get_color("podium_bronze")

	# 1. Tiempo de Especial
	if not retired and player_stage_ms != null:
		var p_ms := int(player_stage_ms)
		var diff := (p_ms - best_stage_ms) / 1000.0
		var sub := _I18n.t("results.scratch") if diff <= 0.001 else _I18n.t("results.gap_to_leader", {"sec": "%.3f" % diff})
		var sub_col := c_gold if diff <= 0.001 else c_info
		target_vbox.add_child(_make_card(_I18n.t("results.stage_time_card"), str(clock_cb.call(p_ms)), sub, c_gold_hi, sub_col))
	else:
		target_vbox.add_child(_make_card(_I18n.t("results.stage_time_card"), _I18n.t("results.dnf"), _I18n.t("results.dnf_sub"), c_danger, c_dim))

	# 2. Posición en Especial
	if not retired and player_stage_ms != null:
		var stage_rank := 1
		for r: Dictionary in rows:
			if not bool(r.get("player", false)) and not bool(r.get("retired", false)):
				var other_ms = r.get("stage_ms")
				if other_ms != null and int(other_ms) < int(player_stage_ms):
					stage_rank += 1
		var rank_color := c_gold if stage_rank == 1 else (c_silver if stage_rank == 2 else (c_bronze if stage_rank == 3 else c_text))
		target_vbox.add_child(_make_card(_I18n.t("results.stage_pos_card"), "P%d" % stage_rank, _I18n.t("results.of_classified", {"n": total_classified}), rank_color, c_dim))
	else:
		target_vbox.add_child(_make_card(_I18n.t("results.stage_pos_card"), _I18n.t("results.dnf"), _I18n.t("results.no_stage_pos"), c_danger, c_dim))

	# 3. Clasificación General
	if not retired and player_total_ms != null:
		var pos_str := _I18n.t("results.pos_in_general", {"pos": player_pos}) if player_pos > 0 else _I18n.t("results.unclassified")
		target_vbox.add_child(_make_card(_I18n.t("results.general_card"), pos_str, _I18n.t("results.accumulated_time", {"time": str(clock_cb.call(player_total_ms))}), c_text, c_dim))
	else:
		target_vbox.add_child(_make_card(_I18n.t("results.general_card"), _I18n.t("results.rejoin"), _I18n.t("results.rejoin_sub"), c_danger, c_dim))

	# 4. Estado y Sanciones
	if penalty_ms > 0:
		var raw_status := str(player_row.get("status", ""))
		var localized_status := _I18n.t("hud.status." + raw_status, {}, raw_status)
		target_vbox.add_child(_make_card(_I18n.t("results.incidents_card"), _I18n.t("results.penalty_applied", {"sec": "%.0f" % (float(penalty_ms) / 1000.0)}), localized_status, c_danger, c_dim))
	elif retired:
		target_vbox.add_child(_make_card(_I18n.t("results.incidents_card"), _I18n.t("results.dnf_registered"), _I18n.t("results.rejoin_note"), c_danger, c_dim))
	else:
		target_vbox.add_child(_make_card(_I18n.t("results.incidents_card"), _I18n.t("results.clean_stage"), _I18n.t("results.clean_stage_sub"), c_success, c_dim))


func _make_card(title_text: String, primary_text: String, sub_text: String, primary_color: Color, sub_color: Color) -> PanelContainer:
	var card := _StatCardScript.new()
	card.set_stat(title_text.to_upper(), primary_text, sub_text, primary_color, sub_color)
	return card
