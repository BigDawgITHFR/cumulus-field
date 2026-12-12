extends RefCounted

var failures: Array[String] = []

func assert_true(cond: bool, msg: String = "") -> void:
	if not cond:
		failures.append("expected true: " + msg)

func assert_eq(a, b, msg: String = "") -> void:
	if a != b:
		failures.append("%s: expected %s, got %s" % [msg, str(b), str(a)])

func assert_near(a: float, b: float, eps: float, msg: String = "") -> void:
	if absf(a - b) > eps:
		failures.append("%s: expected %f±%f, got %f" % [msg, b, eps, a])

func assert_between(a: float, lo: float, hi: float, msg: String = "") -> void:
	if a < lo or a > hi:
		failures.append("%s: %f not in [%f, %f]" % [msg, a, lo, hi])
