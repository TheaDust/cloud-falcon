extends Node3D
## 将岩隼场景中的活动部件接到共用飞行模型。

const Aircraft := preload("res://scripts/aircraft/aircraft.gd")

var aircraft: Aircraft
@onready var exterior: Node3D = $Exterior
@onready var nav_lights: Node3D = $Exterior/NavigationLights
@onready var _fuselage: MeshInstance3D = $Exterior/Fuselage
@onready var _canopy: Node3D = $Exterior/FlightDeckGlazing
@onready var _left_propeller: Node3D = $Exterior/LeftPropeller
@onready var _right_propeller: Node3D = $Exterior/RightPropeller
@onready var _gear: Node3D = $Exterior/LandingGear
@onready var _ailerons: Array[Node3D] = [$Exterior/LeftAileron, $Exterior/RightAileron]
@onready var _flaps: Array[Node3D] = [$Exterior/LeftFlap, $Exterior/RightFlap]
var _aileron_rest: Array[Basis] = []
var _flap_rest: Array[Basis] = []


func _ready() -> void:
	for aileron in _ailerons:
		_aileron_rest.append(aileron.basis)
	for flap in _flaps:
		_flap_rest.append(flap.basis)


func show_flight_exterior(in_cockpit: bool) -> void:
	exterior.show()
	_canopy.visible = not in_cockpit
	_fuselage.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if in_cockpit else GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _process(delta: float) -> void:
	if not exterior.is_visible_in_tree():
		return
	var turn := delta * lerpf(3.0, 48.0, aircraft.engine_power)
	_left_propeller.rotate_z(turn)
	_right_propeller.rotate_z(-turn)
	_gear.scale.y = maxf(0.05, aircraft.gear_extension)
	_gear.visible = aircraft.gear_extension > 0.08

	var roll := deg_to_rad(22.0) * aircraft.cmd_aileron * aircraft.control_health
	var flap_angle := deg_to_rad(38.0) * aircraft.flaps
	for i in _ailerons.size():
		var aileron_angle := roll if i == 0 else -roll
		_ailerons[i].basis = _aileron_rest[i] * Basis(Vector3.RIGHT, aileron_angle)
		_flaps[i].basis = _flap_rest[i] * Basis(Vector3.RIGHT, flap_angle)
