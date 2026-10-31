extends Node
# НЕ ДОБАВЛЯЙ class_name!

signal project_loaded(project_data: Dictionary)
signal project_saved(project_data: Dictionary)

static var _instance: Node

func _ready():
	_instance = self

static func get_instance() -> Node:
	return _instance
