extends "res://scripts/device.gd"

# Тестовая обёртка: имитирует состояние «курсор находится над интерфейсом».
# В headless-режиме Godot не обновляет gui_get_hovered_control(), поэтому
# проверяем именно ветку защиты в обработчике клика по устройству.


func _is_pointer_over_gui() -> bool:
	return true
