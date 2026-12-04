extends MarginContainer
class_name ConfigPanel

const SECTION_SETTINGS := "settings"
const SECTION_INTERFACE := "interface"
const SECTION_ROUTER_ALGORITHM := "router_algorithm"
const SECTION_ROUTER_STATIC := "router_static"
const SECTION_ROUTER_RIP := "router_rip"
const ROUTER_SECTIONS: Array[String] = [
	SECTION_ROUTER_ALGORITHM,
	SECTION_ROUTER_STATIC,
	SECTION_ROUTER_RIP,
]

@onready var nav_panel: PanelContainer = $Root/NavPanel
@onready var global_header_button: Button = $Root/NavPanel/NavScroll/NavList/GlobalHeaderButton
@onready var global_items: VBoxContainer = $Root/NavPanel/NavScroll/NavList/GlobalItems
@onready var settings_button: Button = $Root/NavPanel/NavScroll/NavList/GlobalItems/SettingsButton
@onready var router_algorithm_button: Button = $Root/NavPanel/NavScroll/NavList/GlobalItems/RouterAlgorithmButton
@onready var router_static_button: Button = $Root/NavPanel/NavScroll/NavList/GlobalItems/RouterStaticButton
@onready var router_rip_button: Button = $Root/NavPanel/NavScroll/NavList/GlobalItems/RouterRipButton
@onready var interface_header_button: Button = $Root/NavPanel/NavScroll/NavList/InterfaceHeaderButton
@onready var interface_items: VBoxContainer = $Root/NavPanel/NavScroll/NavList/InterfaceItems
@onready var global_page: GlobalSettingsPage = $Root/PageStack/GlobalSettingsPage
@onready var switch_global_page: SwitchGlobalSettingsPage = $Root/PageStack/SwitchGlobalSettingsPage
@onready var hub_global_page: HubGlobalSettingsPage = $Root/PageStack/HubGlobalSettingsPage
@onready var access_point_global_page: AccessPointGlobalSettingsPage = $Root/PageStack/AccessPointGlobalSettingsPage
@onready var router_global_page: RouterGlobalSettingsPage = $Root/PageStack/RouterGlobalSettingsPage
@onready var router_algorithm_page: RouterAlgorithmSettingsPage = $Root/PageStack/RouterAlgorithmSettingsPage
@onready var router_static_page: RouterStaticRoutesPage = $Root/PageStack/RouterStaticRoutesPage
@onready var router_rip_page: RouterRipPage = $Root/PageStack/RouterRipPage
@onready var interface_page_host: Control = $Root/PageStack/InterfacePageHost

var device: Device = null
var selected_interface_name: String = ""
var current_section: String = SECTION_SETTINGS

# Состояния групп независимы. Свёрнутая группа скрывает только свои пункты.
var global_expanded: bool = true
var interface_expanded: bool = true

var _nav_group: ButtonGroup
var _interface_buttons: Dictionary = {}
var _interface_page: Control = null
var _interface_page_path: String = ""


func _ready() -> void:
	_apply_styles()
	_nav_group = ButtonGroup.new()
	_nav_group.allow_unpress = false
	settings_button.button_group = _nav_group
	settings_button.button_pressed = true
	for button in [router_algorithm_button, router_static_button, router_rip_button]:
		button.button_group = _nav_group
		button.toggle_mode = true
		button.visible = false

	settings_button.pressed.connect(_on_settings_pressed)
	router_algorithm_button.pressed.connect(
		_on_router_section_pressed.bind(SECTION_ROUTER_ALGORITHM)
	)
	router_static_button.pressed.connect(
		_on_router_section_pressed.bind(SECTION_ROUTER_STATIC)
	)
	router_rip_button.pressed.connect(
		_on_router_section_pressed.bind(SECTION_ROUTER_RIP)
	)
	global_header_button.pressed.connect(_toggle_global_group)
	interface_header_button.pressed.connect(_toggle_interface_group)
	global_page.interface_selected.connect(_on_interface_selected_from_settings)
	_apply_group_visibility()


func setup(dev: Device) -> void:
	if device != null and device.interfaces_changed.is_connected(_on_interfaces_changed):
		device.interfaces_changed.disconnect(_on_interfaces_changed)

	device = dev
	if device != null and not device.interfaces_changed.is_connected(_on_interfaces_changed):
		device.interfaces_changed.connect(_on_interfaces_changed)

	_free_interface_page()
	selected_interface_name = ""
	if device != null and not device.interfaces.is_empty():
		selected_interface_name = device.interfaces[0].interface_name

	_apply_device_visibility()
	_build_interface_nav()
	var settings_page := _get_settings_page()
	if settings_page.has_method("setup"):
		settings_page.setup(device, selected_interface_name)
	_show_settings()


func refresh() -> void:
	refresh_interfaces()


func refresh_interfaces() -> void:
	if device == null:
		selected_interface_name = ""
		_build_interface_nav()
		return

	if selected_interface_name.is_empty() or device.get_interface(selected_interface_name) == null:
		selected_interface_name = (
			device.interfaces[0].interface_name if not device.interfaces.is_empty() else ""
		)

	_build_interface_nav()

	if current_section == SECTION_SETTINGS:
		var settings_page := _get_settings_page()
		if settings_page.has_method("set_selected_interface"):
			settings_page.set_selected_interface(selected_interface_name)
		if settings_page.has_method("refresh"):
			settings_page.refresh()
		return

	if current_section in ROUTER_SECTIONS:
		var router_page := _get_router_page(current_section)
		if router_page != null and router_page.has_method("refresh"):
			router_page.refresh()
		_update_nav_selection()
		return

	var iface := device.get_interface(selected_interface_name)
	if iface == null:
		_show_settings()
		return
	_display_interface(iface)


func commit_pending() -> void:
	_commit_current_section()


# Контекст для кнопки «?» в окне устройства и на странице Config.
func get_current_context_id() -> String:
	match current_section:
		SECTION_SETTINGS:
			return "config.settings"
		SECTION_ROUTER_ALGORITHM:
			return "config.router.algorithm"
		SECTION_ROUTER_STATIC:
			return "config.router.static"
		SECTION_ROUTER_RIP:
			return "config.router.rip"
		SECTION_INTERFACE:
			if device != null:
				var iface := device.get_interface(selected_interface_name)
				if iface != null:
					return _interface_context_id(iface)
			return "config.interface"
	return "config.overview"


func _interface_context_id(iface: DeviceInterface) -> String:
	if iface.interface_kind == "wireless":
		return "config.wireless"
	if iface.interface_kind == "cellular":
		return "config.cellular"
	if iface.interface_kind == "bluetooth":
		return "config.interface"
	if iface.source_module == ModuleCatalog.PT_HOST_NM_1AM:
		return "config.modem"
	return "config.interface"


func _device_type() -> String:
	return str(device.device_type) if device != null else ""


func _attach_page_help(page: Control, context_id: String) -> void:
	if page == null:
		return
	var header := page.find_child("HeaderPanel", true, false) as Control
	if header == null:
		return
	ContextHelp.attach_to_header(
		header,
		context_id,
		_device_type(),
		"Справка по этой странице настроек"
	)


func _build_interface_nav() -> void:
	for child in interface_items.get_children():
		interface_items.remove_child(child)
		child.queue_free()
	_interface_buttons.clear()

	if device != null and not _is_hub():
		for iface in device.interfaces:
			var button := Button.new()
			button.text = iface.interface_name
			button.toggle_mode = true
			button.button_group = _nav_group
			button.focus_mode = Control.FOCUS_NONE
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			PanelNavStyles.apply_item_button(
				button,
				global_header_button.get_theme_font("font"),
				HORIZONTAL_ALIGNMENT_LEFT
			)
			button.pressed.connect(_on_interface_button_pressed.bind(iface.interface_name))
			interface_items.add_child(button)
			_interface_buttons[iface.interface_name] = button

	if _interface_buttons.is_empty():
		var empty_label := Label.new()
		empty_label.text = "Нет интерфейсов"
		empty_label.custom_minimum_size = Vector2(0, PanelNavStyles.ITEM_HEIGHT)
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ConfigStyles.apply_label(empty_label, 12, true)
		interface_items.add_child(empty_label)

	_update_nav_selection()


func _update_nav_selection() -> void:
	for interface_name in _interface_buttons:
		var button: Button = _interface_buttons[interface_name]
		button.button_pressed = (
			current_section == SECTION_INTERFACE
			and interface_name == selected_interface_name
		)
	if current_section == SECTION_SETTINGS:
		settings_button.button_pressed = true
	router_algorithm_button.button_pressed = (
		current_section == SECTION_ROUTER_ALGORITHM
	)
	router_static_button.button_pressed = current_section == SECTION_ROUTER_STATIC
	router_rip_button.button_pressed = current_section == SECTION_ROUTER_RIP


func _toggle_global_group() -> void:
	global_expanded = not global_expanded
	_apply_group_visibility()


func _toggle_interface_group() -> void:
	interface_expanded = not interface_expanded
	_apply_group_visibility()


func _apply_group_visibility() -> void:
	global_items.visible = global_expanded
	interface_items.visible = interface_expanded and not _is_hub()


func _apply_device_visibility() -> void:
	var show_interfaces := not _is_hub()
	interface_header_button.visible = show_interfaces
	interface_items.visible = show_interfaces and interface_expanded
	var show_router_pages := _is_router()
	router_algorithm_button.visible = show_router_pages
	router_static_button.visible = show_router_pages
	router_rip_button.visible = show_router_pages
	if not show_router_pages and current_section in ROUTER_SECTIONS:
		current_section = SECTION_SETTINGS


func _on_settings_pressed() -> void:
	_show_settings()


func _on_router_section_pressed(section: String) -> void:
	_show_router_section(section)


func _show_router_section(section: String) -> void:
	if device == null or not _is_router() or section not in ROUTER_SECTIONS:
		return
	_commit_current_section()
	current_section = section
	var page := _get_router_page(section)
	global_page.visible = false
	switch_global_page.visible = false
	hub_global_page.visible = false
	access_point_global_page.visible = false
	router_global_page.visible = false
	router_algorithm_page.visible = page == router_algorithm_page
	router_static_page.visible = page == router_static_page
	router_rip_page.visible = page == router_rip_page
	interface_page_host.visible = false
	if page != null:
		if page.has_method("setup"):
			page.setup(device, selected_interface_name)
		if page.has_method("refresh"):
			page.refresh()
		_attach_page_help(page, get_current_context_id())
	_update_nav_selection()


func _get_router_page(section: String) -> Control:
	match section:
		SECTION_ROUTER_ALGORITHM:
			return router_algorithm_page
		SECTION_ROUTER_STATIC:
			return router_static_page
		SECTION_ROUTER_RIP:
			return router_rip_page
		_:
			return null


func _show_settings() -> void:
	_commit_current_section()
	current_section = SECTION_SETTINGS
	var settings_page := _get_settings_page()
	global_page.visible = settings_page == global_page
	switch_global_page.visible = settings_page == switch_global_page
	hub_global_page.visible = settings_page == hub_global_page
	access_point_global_page.visible = settings_page == access_point_global_page
	router_global_page.visible = settings_page == router_global_page
	router_algorithm_page.visible = false
	router_static_page.visible = false
	router_rip_page.visible = false
	interface_page_host.visible = false
	settings_button.button_pressed = true
	if settings_page.has_method("set_selected_interface"):
		settings_page.set_selected_interface(selected_interface_name)
	if settings_page.has_method("refresh"):
		settings_page.refresh()
	_attach_page_help(settings_page, "config.settings")
	_update_nav_selection()


func _on_interface_button_pressed(interface_name: String) -> void:
	_show_interface(interface_name)


func _show_interface(interface_name: String) -> void:
	if device == null:
		return
	var iface := device.get_interface(interface_name)
	if iface == null:
		refresh_interfaces()
		return

	_commit_current_section()
	_display_interface(iface)


func _display_interface(iface: DeviceInterface) -> void:
	if device == null or iface == null:
		return

	current_section = SECTION_INTERFACE
	selected_interface_name = iface.interface_name
	var settings_page := _get_settings_page()
	if settings_page.has_method("set_selected_interface"):
		settings_page.set_selected_interface(selected_interface_name)

	_ensure_interface_page(iface)
	if _interface_page != null and _interface_page.has_method("setup"):
		_interface_page.setup(device, iface, iface.source_module)

	global_page.visible = false
	switch_global_page.visible = false
	hub_global_page.visible = false
	access_point_global_page.visible = false
	router_global_page.visible = false
	router_algorithm_page.visible = false
	router_static_page.visible = false
	router_rip_page.visible = false
	interface_page_host.visible = true
	_attach_page_help(_interface_page, _interface_context_id(iface))
	_update_nav_selection()


func _on_interface_selected_from_settings(interface_name: String) -> void:
	selected_interface_name = interface_name
	if current_section == SECTION_INTERFACE:
		var iface := device.get_interface(interface_name) if device != null else null
		if iface != null:
			_display_interface(iface)


# Публичный переход к интерфейсу нужен подсказкам уровня.
func show_interface(interface_name: String) -> void:
	_show_interface(interface_name)


func get_interface_page() -> Control:
	return _interface_page


func _on_interfaces_changed() -> void:
	refresh_interfaces()


func _ensure_interface_page(iface: DeviceInterface) -> void:
	var page_scene := ConfigPageRegistry.get_page_scene_for_interface(
		iface.source_module,
		iface.interface_kind,
		device.device_type if device != null else ""
	)
	if page_scene == null:
		return

	var path := page_scene.resource_path
	if _interface_page != null and _interface_page_path == path:
		return

	_free_interface_page()
	_interface_page = page_scene.instantiate()
	_interface_page_path = path
	_interface_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	interface_page_host.add_child(_interface_page)


func _free_interface_page() -> void:
	if _interface_page == null:
		return
	if _interface_page.get_parent() != null:
		_interface_page.get_parent().remove_child(_interface_page)
	_interface_page.queue_free()
	_interface_page = null
	_interface_page_path = ""


func _commit_current_section() -> void:
	if current_section == SECTION_SETTINGS:
		var settings_page := _get_settings_page()
		if settings_page.has_method("commit_pending"):
			settings_page.commit_pending()
	elif current_section in ROUTER_SECTIONS:
		var router_page := _get_router_page(current_section)
		if router_page != null and router_page.has_method("commit_pending"):
			router_page.commit_pending()
	elif _interface_page != null and _interface_page.has_method("commit_pending"):
		_interface_page.commit_pending()


func _get_settings_page() -> Control:
	if device != null and device.device_type == "Switch":
		return switch_global_page
	if device != null and device.device_type == "Hub":
		return hub_global_page
	if device != null and device.device_type == "AccessPoint":
		return access_point_global_page
	if device != null and device.device_type == "Router":
		return router_global_page
	return global_page


func _is_hub() -> bool:
	return device != null and device.device_type == "Hub"


func _is_router() -> bool:
	return device != null and device.device_type == "Router"


func _apply_styles() -> void:
	nav_panel.add_theme_stylebox_override("panel", PanelNavStyles.make_panel_style())
	PanelNavStyles.apply_header_button(global_header_button)
	PanelNavStyles.apply_header_button(interface_header_button)
	for button in [
		settings_button,
		router_algorithm_button,
		router_static_button,
		router_rip_button,
	]:
		PanelNavStyles.apply_item_button(
			button,
			global_header_button.get_theme_font("font"),
			HORIZONTAL_ALIGNMENT_LEFT
		)
