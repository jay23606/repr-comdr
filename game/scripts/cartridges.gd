extends RefCounted
## The folder with the player's cartridge images (#119): "cartridges" beside
## the game, or one chosen in Settings.
## Preloaded, not class_name (see main.gd).

const WEB_DIR := "user://cartridges"  # a page sees no folders, only files given to it


static func default_dir() -> String:
	if OS.has_feature("web"):
		return WEB_DIR
	if OS.has_feature("editor"):  # run from the sources
		return ProjectSettings.globalize_path("res://cartridges")
	return beside(OS.get_executable_path())


## The folder next to the program; on a Mac next to the .app, not inside it.
static func beside(program: String) -> String:
	var dir := program.get_base_dir()
	if dir.ends_with(".app/Contents/MacOS"):
		dir = dir.get_base_dir().get_base_dir().get_base_dir()
	return dir.path_join("cartridges")


## Names of the .crt files in a folder, sorted; empty if there is no folder.
static func list(dir: String) -> Array[String]:
	var found: Array[String] = []
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			if f.get_extension().to_lower() == "crt":
				found.append(f)
	found.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	return found


## A file name as a label for the round menu: words that wrap, not too long.
static func label(file: String) -> String:
	var words: Array[String] = []
	for w in file.get_basename().replace("_", " ").replace("-", " ").replace(".", " ").split(" ", false):
		words.append(w if w.length() <= 11 else w.left(10) + "…")
	return " ".join(words.slice(0, 3)) + ("…" if words.size() > 3 else "")
