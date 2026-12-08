extends SceneTree
## A center view leaves the chunk edges free. A view that covers the chunk leaves none.

const DeerStock = preload("res://scripts/systems/deer_stock.gd")


func _init() -> void:
	var chunk := Vector2i.ZERO
	var center := Rect2(624, 724, 800, 600)
	var edges: Array = DeerStock.unseen_edges(chunk, center)
	if edges.size() == 4:
		print("PASS center view leaves every edge unseen")
	else:
		print("FAIL center view leaves every edge unseen %s" % str(edges))
	var cover := Rect2(-100, -100, 2300, 2300)
	var none: Array = DeerStock.unseen_edges(chunk, cover)
	if none.is_empty():
		print("PASS a view of the whole chunk has no unseen edge")
	else:
		print("FAIL a view of the whole chunk has no unseen edge %s" % str(none))
	print("DEER_STOCK_TEST done")
	quit()
