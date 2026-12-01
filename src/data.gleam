//// The library of saved drawings. A drawing is a name and the source of its draw
//// function.
////
//// The whole library is one localStorage string: JSON whose "source" fields are
//// the draw-function text itself, so a search of localStorage finds what was typed.

import examples
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result

// ── localStorage (data_ffi.mjs) ───────────────────────────────────────────────

/// The string stored in localStorage under key, or an Error if there isn't one.
@external(javascript, "./data_ffi.mjs", "storageGet")
pub fn storage_get(key: String) -> Result(String, Nil)

/// Store value in localStorage under key, replacing anything already there. If that
/// isn't possible, this logs the reason to the browser console.
@external(javascript, "./data_ffi.mjs", "storageSet")
pub fn storage_set(key: String, value: String) -> Nil

// ── The new-drawing prompt (data_ffi.mjs) ─────────────────────────────────────

/// Prompt the user to name a new drawing; "" (empty string) means they
/// cancelled or left it blank.
@external(javascript, "./data_ffi.mjs", "promptDrawingName")
pub fn prompt_drawing_name() -> String

// ── Library ───────────────────────────────────────────────────────────────────

/// One saved drawing: the name shown in the menu and the source in the editor.
pub type Drawing {
  Drawing(name: String, source: String)
}

/// Every drawing, plus the name of the one that should be open.
pub type Library {
  Library(open: String, drawings: List(Drawing))
}

const storage_key = "animator.library"

/// A drawing that parses and draws nothing, used when the user names a new one.
pub const blank_source = "fn draw(shape_slider: Int) -> List(Path) {\n  []\n}\n"

/// The examples, with the first one open. Used when nothing is saved yet.
pub fn starting_library() -> Library {
  case example_drawings() {
    [] -> Library(open: "", drawings: [])
    [first, ..] as drawings -> Library(open: first.name, drawings: drawings)
  }
}

/// The library in localStorage, or the examples when there is nothing usable.
pub fn load() -> Library {
  case storage_get(storage_key) {
    Error(Nil) -> starting_library()
    Ok(text) ->
      case json.parse(text, library_decoder()) {
        Ok(library) ->
          result.unwrap(normalize(library), starting_library())
          |> add_missing_examples
        Error(_) -> starting_library()
      }
  }
}

// Examples added after a library was first saved (such as pebble) should still
// show up. Drawings the user already has keep their saved source.
fn add_missing_examples(library: Library) -> Library {
  let missing =
    list.filter(example_drawings(), fn(example) {
      list.all(library.drawings, fn(drawing) { drawing.name != example.name })
    })
  Library(..library, drawings: list.append(library.drawings, missing))
}

fn example_drawings() -> List(Drawing) {
  list.map(examples.all, fn(entry) { Drawing(name: entry.0, source: entry.1) })
}

/// Replace the saved library. The stored text contains each drawing's source.
pub fn save(library: Library) -> Nil {
  storage_set(storage_key, json.to_string(encode_library(library)))
}

/// The source of the open drawing, or "" when that name is missing.
pub fn open_source(library: Library) -> String {
  case list.find(library.drawings, fn(drawing) { drawing.name == library.open }) {
    Ok(drawing) -> drawing.source
    Error(Nil) -> ""
  }
}

/// Remember which drawing is open. The name must already be in the library.
pub fn focus(library: Library, name: String) -> Library {
  case list.find(library.drawings, fn(drawing) { drawing.name == name }) {
    Ok(_) -> Library(..library, open: name)
    Error(Nil) -> library
  }
}

/// Replace the open drawing's source, leaving the others alone.
pub fn write_open(library: Library, source: String) -> Library {
  Library(
    ..library,
    drawings: list.map(library.drawings, fn(drawing) {
      case drawing.name == library.open {
        True -> Drawing(..drawing, source: source)
        False -> drawing
      }
    }),
  )
}

/// Append a drawing and make it the open one.
pub fn add(library: Library, name: String, source: String) -> Library {
  Library(
    open: name,
    drawings: list.append(library.drawings, [Drawing(name: name, source: source)]),
  )
}

fn normalize(library: Library) -> Result(Library, Nil) {
  case library.drawings {
    [] -> Error(Nil)
    [first, ..] ->
      case list.find(library.drawings, fn(drawing) { drawing.name == library.open }) {
        Ok(_) -> Ok(library)
        Error(Nil) -> Ok(Library(..library, open: first.name))
      }
  }
}

fn encode_library(library: Library) -> json.Json {
  json.object([
    #("open", json.string(library.open)),
    #("drawings", json.array(library.drawings, encode_drawing)),
  ])
}

fn encode_drawing(drawing: Drawing) -> json.Json {
  json.object([
    #("name", json.string(drawing.name)),
    #("source", json.string(drawing.source)),
  ])
}

fn library_decoder() -> decode.Decoder(Library) {
  use open <- decode.field("open", decode.string)
  use drawings <- decode.field("drawings", decode.list(drawing_decoder()))
  decode.success(Library(open: open, drawings: drawings))
}

fn drawing_decoder() -> decode.Decoder(Drawing) {
  use name <- decode.field("name", decode.string)
  use source <- decode.field("source", decode.string)
  decode.success(Drawing(name: name, source: source))
}
