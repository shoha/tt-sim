class_name NodeUtils

## Utility functions for Node tree manipulation.
## Provides helpers for node ownership.


## Set all children of a node to be owned by that node.
## Useful for programmatically built scene trees that need to be saved.
## @param p_owner: The node that should own all its descendants
static func set_own_children(p_owner: Node) -> void:
	for child in p_owner.get_children():
		_set_owner_recursive(p_owner, child)


## Recursively set the owner of a node and all its descendants.
## @param p_owner: The node to set as owner
## @param p_node: The node (and its descendants) to set ownership on
static func _set_owner_recursive(p_owner: Node, p_node: Node) -> void:
	p_node.owner = p_owner
	for child in p_node.get_children():
		_set_owner_recursive(p_owner, child)
