extends Camera3D

var target    := Vector3(0, 5, 0)
var yaw       := 0.0
var pitch     := -0.3
var radius    := 20.0
var _dragging := false

const MOUSE_SENS  := 0.005
const ZOOM_STEP   := 2.0
const ZOOM_MIN    := 3.0
const ZOOM_MAX    := 80.0
const MOVE_SPEED  := 5.0   # units/sec for W/S vertical pan
const ORBIT_SPEED := 1.5   # rad/sec for A/D orbit


func _ready() -> void:
	_update_transform()


func _process(delta: float) -> void:
	var changed := false
	if Input.is_key_pressed(KEY_W):
		target.y += MOVE_SPEED * delta
		changed = true
	if Input.is_key_pressed(KEY_S):
		target.y -= MOVE_SPEED * delta
		changed = true
	if Input.is_key_pressed(KEY_A):
		yaw -= ORBIT_SPEED * delta
		changed = true
	if Input.is_key_pressed(KEY_D):
		yaw += ORBIT_SPEED * delta
		changed = true
	if changed:
		_update_transform()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_MIDDLE:
				_dragging = event.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					radius = clampf(radius - ZOOM_STEP, ZOOM_MIN, ZOOM_MAX)
					_update_transform()
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					radius = clampf(radius + ZOOM_STEP, ZOOM_MIN, ZOOM_MAX)
					_update_transform()
	elif event is InputEventMouseMotion and _dragging:
		yaw   -= event.relative.x * MOUSE_SENS
		pitch -= event.relative.y * MOUSE_SENS
		pitch  = clampf(pitch, -PI / 2.0 + 0.05, PI / 2.0 - 0.05)
		_update_transform()


func _update_transform() -> void:
	var offset := Vector3(
		radius * cos(pitch) * sin(yaw),
		radius * sin(pitch),
		radius * cos(pitch) * cos(yaw)
	)
	global_position = target + offset
	look_at(target, Vector3.UP)
