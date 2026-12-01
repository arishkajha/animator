//// Animator -- an application for program-generated drawings.

import builtins
import data
import drawing
import editor
import errors
import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import lustre
import lustre/attribute as attr
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import parser
import render
import shape.{type Path}

/// Your app's public address, once you've deployed it in Problem 13, such as
/// "https://your-username.github.io/animator/".
pub const public_url = "https://arishkajha.github.io/animator/"

/// Set to True if you would like your app's URL included in the course gallery.
pub const include_app_in_gallery = False

/// A link to your video from Problem 14, which anyone with the link can watch.
pub const video_url = ""

/// Set to True if you would like your video included in the course gallery.
pub const include_video_in_gallery = False

// The select value that asks for a new drawing instead of opening one.
const new_drawing = "\u{0000}"

// ── Model ──────────────────────────────────────────────────────────────────────

pub type Model {
  Model(
    // Saved drawings and which one is open. Its source is what the editor shows.
    library: data.Library,
    // Whether the code editor is shown.
    code_open: Bool,
    // Empty when the current code drew successfully; otherwise the message to show.
    output: String,
    // The integer passed to draw. The reference documents it as the range [0, 100].
    shape_slider: Int,
    // Playback rate as a multiple of normal speed. Negative plays backward.
    speed: Float,
    // Stroke colour of the drawing, and of the companion when it can wear it.
    ink: String,
    // The companion generated for the current source. A new source gets a new one.
    cast: Cast,
    cast_source: String,
    // Whether the companion's backstory card is open.
    story_open: Bool,
    // The story fetched for this opening, or "" while a new one is being written.
    story_text: String,
    // Which request is current, so a slow reply cannot replace a newer opening.
    story_gen: Int,
    // The encouragement currently on screen, or "" when none is showing.
    bubble: String,
    // Which encouragement comes next, and a generation so an old timer cannot
    // dismiss a newer bubble.
    phrase_index: Int,
    bubble_gen: Int,
  )
}

// How the companion is built from the source text, not from the drawing.
// Length picks the body. Each `case` adds ears, and enough of them grow horns.
pub type Build {
  Tiny
  Small
  Grown
  Tall
}

pub type Look {
  Look(build: Build, cases: Int, helpers: Int)
}

pub type Cast {
  Nobody
  Somebody(name: String, look: Look)
}

pub type Msg {
  SetCode(String)
  SetShape(String)
  SetSpeed(String)
  SetInk(String)
  SelectDrawing(String)
  ToggleStory
  StoryArrived(Int, String)
  Encourage
  DismissBubble(Int)

  // Layout controls
  ToggleCode
}

// ── Init ───────────────────────────────────────────────────────────────────────

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let library = data.load()
  let source = data.open_source(library)
  #(
    Model(
      library: library,
      code_open: True,
      output: "",
      shape_slider: 0,
      speed: 1.0,
      ink: "#e8d8b0",
      cast: Nobody,
      cast_source: "",
      story_open: False,
      story_text: "",
      story_gen: 0,
      bubble: "",
      phrase_index: 0,
      bubble_gen: 0,
    ),
    // Effects that happen automatically at the start go here.
    // Mounting does not evaluate, so SetCode draws this source and stores it.
    effect.batch([
      editor.mount(source, SetCode),
      effect.from(fn(dispatch) { dispatch(SetCode(source)) }),
      later(3000, Encourage),
    ]),
  )
}

@external(javascript, "./app_ffi.mjs", "later")
fn do_later(ms: Int, callback: fn() -> Nil) -> Nil

fn later(ms: Int, message: Msg) -> Effect(Msg) {
  effect.from(fn(dispatch) { do_later(ms, fn() { dispatch(message) }) })
}

@external(javascript, "./app_ffi.mjs", "writeStory")
fn do_write_story(name: String, kind: String, callback: fn(String) -> Nil) -> Nil

// Ask for a new backstory. An empty reply means the request failed, and the
// caller keeps the story written in the app.
fn request_story(model: Model, gen: Int) -> Effect(Msg) {
  let kind = case model.cast {
    Nobody -> "They have only just arrived."
    Somebody(_, look) -> "They look " <> look_phrase(look) <> "."
  }
  effect.from(fn(dispatch) {
    do_write_story(cast_name(model), kind, fn(text) {
      dispatch(StoryArrived(gen, text))
    })
  })
}

// Parse and evaluate a draw function at the given shape-slider value, returning
// the rendered paths on success, or a human-readable message on failure.
fn run_source(shape_slider: Int, source: String) -> Result(List(Path), String) {
  case parser.parse_program(source, builtins.global_frame()) {
    Error(msg) -> Error(msg)
    Ok(program) ->
      drawing.try_draw(shape_slider, program)
      // Convert Error(EvalError) to Error(String) with a useful error message.
      |> result.map_error(errors.error_message)
  }
}

// Push a finished drawing to the canvas in the chosen ink. reset_clock is for a
// new program, which should play from the start: set_drawing keeps the current
// time, so a drawing that replaces a finished one would otherwise appear
// already complete. A shape-slider or colour change leaves the clock alone.
fn show_drawing(
  paths: List(Path),
  color: String,
  reset_clock: Bool,
) -> Effect(Msg) {
  let rendered =
    list.flat_map(paths, fn(path) { render.render_path(path, color) })
  effect.from(fn(_dispatch) {
    case reset_clock {
      True -> render.reset_clock()
      False -> Nil
    }
    render.set_drawing(rendered)
  })
}

// A range input reports whole rates as "1" or "-2". gleam's float.parse only
// accepts a decimal point, so those fall through to int parsing.
fn parse_rate(raw: String) -> Result(Float, Nil) {
  case float.parse(raw) {
    Ok(rate) -> Ok(rate)
    Error(Nil) -> result.map(int.parse(raw), int.to_float)
  }
}

// A new source grows a new companion. The same source keeps its name, so dragging
// the shape slider does not rename anyone.
fn adopt(model: Model, source: String) -> Model {
  case model.cast_source == source {
    True -> model
    False ->
      Model(
        ..model,
        cast_source: source,
        cast: Somebody(name: cast_name_for(source), look: look_of(source)),
        story_text: "",
      )
  }
}

// The body follows how much was typed. `case` and `fn` are counted as whole
// words, so a name like "lowercase" does not grow an ear.
fn look_of(source: String) -> Look {
  Look(
    build: build_of(string.length(source)),
    cases: count_keyword(source, "case"),
    helpers: count_keyword(source, "fn"),
  )
}

fn build_of(letters: Int) -> Build {
  case letters {
    n if n < 80 -> Tiny
    n if n < 200 -> Small
    n if n < 450 -> Grown
    _ -> Tall
  }
}

fn count_keyword(source: String, word: String) -> Int {
  let padded =
    " "
    <> source
    |> string.replace("\n", " ")
    |> string.replace("\t", " ")
    <> " "
  list.length(string.split(padded, " " <> word <> " ")) - 1
}

fn look_phrase(look: Look) -> String {
  let body = case look.build {
    Tiny -> "small and round, because the code is short"
    Small -> "loaf-shaped, from a modest amount of code"
    Grown -> "round and full, from a longer program"
    Tall -> "tall, because the code has grown long"
  }
  let ears = case look.cases {
    0 -> "they have no ears, since there is no case"
    1 -> "one case gave them little nubs for ears"
    n if n < 4 -> int.to_string(n) <> " cases gave them pointed ears"
    n -> int.to_string(n) <> " cases grew them horns"
  }
  body <> ", and " <> ears
}

fn cast_name(model: Model) -> String {
  case model.cast {
    Nobody -> "Someone"
    Somebody(name, _) -> name
  }
}

fn cast_name_for(source: String) -> String {
  let names = [
    "Moth", "Pip", "Nim", "Lark", "Bram", "Sable", "Wisp", "Cinder", "Marlow",
    "Juniper", "Quill", "Moss", "Indigo", "Nettle", "Fenn", "Bramble",
  ]
  pick(names, hash_string(source))
}

fn pick(options: List(String), index: Int) -> String {
  case list.length(options) {
    0 -> "Someone"
    count ->
      case int.modulo(index, count) {
        Ok(n) ->
          case list.drop(options, n) {
            [name, ..] -> name
            [] -> "Someone"
          }
        Error(Nil) -> "Someone"
      }
  }
}

fn hash_string(text: String) -> Int {
  use acc, cp <- list.fold(string.to_utf_codepoints(text), 0)
  let mixed = acc * 33 + string.utf_codepoint_to_int(cp)
  case int.modulo(mixed, 1_000_003) {
    Ok(n) -> n
    Error(Nil) -> 0
  }
}

fn story_of(model: Model) -> String {
  let name = cast_name(model)
  case model.cast {
    Nobody -> name <> " has not met a drawing yet."
    Somebody(_, look) ->
      name
      <> " is "
      <> look_phrase(look)
      <> ". The cheeks take the colour you picked, and the eyes follow the shape slider."
  }
}

// A broken program draws nothing, so the previous animation does not linger
// as if the new code had succeeded.
fn clear_drawing() -> Effect(Msg) {
  effect.from(fn(_dispatch) { render.set_drawing([]) })
}

// ── Update ─────────────────────────────────────────────────────────────────────

// Evaluate source at the model's shape slider. A new program restarts the
// animation; a shape change keeps the clock. A program that does not parse or
// evaluate leaves the canvas empty and keeps the message for the user.
fn paint(
  model: Model,
  source: String,
  reset_clock: Bool,
) -> #(Model, Effect(Msg)) {
  let had_error = model.output != ""
  let model = adopt(model, source)
  case run_source(model.shape_slider, source) {
    Ok(paths) -> {
      let model = Model(..model, output: "")
      let #(model, cheer) = case had_error {
        True ->
          show_bubble(model, "You're doing great.")
        False -> #(model, effect.none())
      }
      #(
        model,
        effect.batch([show_drawing(paths, model.ink, reset_clock), cheer]),
      )
    }
    Error(msg) -> #(Model(..model, output: msg), clear_drawing())
  }
}

// Short notes that cycle while you work. The index wraps so the timer can run.
fn encouragements() -> List(String) {
  [
    "You're doing great.",
    "Keep it up.",
    "The world is your canvas.",
    "Look at you go.",
    "That line has guts.",
    "Nice. Do another.",
    "You've got this.",
    "Make a mess. It's allowed.",
    "One more stroke.",
    "Proud of this one.",
  ]
}

fn show_bubble(model: Model, text: String) -> #(Model, Effect(Msg)) {
  let gen = model.bubble_gen + 1
  #(
    Model(..model, bubble: text, bubble_gen: gen),
    later(3500, DismissBubble(gen)),
  )
}

fn encourage(model: Model) -> #(Model, Effect(Msg)) {
  let phrases = encouragements()
  let count = list.length(phrases)
  let index = case int.modulo(model.phrase_index, count) {
    Ok(n) -> n
    Error(Nil) -> 0
  }
  let text = case list.drop(phrases, index) {
    [phrase, ..] -> phrase
    [] -> ""
  }
  let #(model, dismiss) =
    show_bubble(Model(..model, phrase_index: index + 1), text)
  #(model, effect.batch([dismiss, later(6000, Encourage)]))
}

// Store the open drawing's latest source, then draw it from the start.
fn save_and_paint(model: Model, source: String) -> #(Model, Effect(Msg)) {
  let library = data.write_open(model.library, source)
  data.save(library)
  paint(Model(..model, library: library), source, True)
}

// Show one library drawing in the editor and on the canvas, and remember it
// as the open drawing so a reload comes back to it.
fn open_drawing(model: Model, name: String) -> #(Model, Effect(Msg)) {
  let library = data.focus(model.library, name)
  let source = data.open_source(library)
  data.save(library)
  let #(model, draw) = paint(Model(..model, library: library), source, True)
  #(model, effect.batch([editor.mount(source, SetCode), draw]))
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleCode -> #(Model(..model, code_open: !model.code_open), effect.none())

    // After each keystroke in the editor, save the open drawing and animate it.
    SetCode(text) -> save_and_paint(model, text)

    SetShape(raw) ->
      case int.parse(raw) {
        Ok(n) ->
          paint(
            Model(..model, shape_slider: n),
            data.open_source(model.library),
            False,
          )
        Error(Nil) -> #(model, effect.none())
      }

    SetInk(color) -> {
      let model = Model(..model, ink: color)
      case model.output {
        "" -> paint(model, data.open_source(model.library), False)
        _ -> #(model, effect.none())
      }
    }

    SetSpeed(raw) ->
      case parse_rate(raw) {
        Ok(rate) -> #(
          Model(..model, speed: rate),
          effect.from(fn(_dispatch) { render.set_speed(rate) }),
        )
        Error(Nil) -> #(model, effect.none())
      }

    SelectDrawing(name) ->
      case name == new_drawing {
        True -> create_drawing(model)
        False -> open_drawing(model, name)
      }

    ToggleStory ->
      case model.story_open {
        True -> #(Model(..model, story_open: False), effect.none())
        False -> {
          let gen = model.story_gen + 1
          #(
            Model(..model, story_open: True, story_text: "", story_gen: gen),
            request_story(model, gen),
          )
        }
      }

    StoryArrived(gen, text) ->
      case gen == model.story_gen && model.story_open {
        True ->
          case string.trim(text) {
            "" -> #(Model(..model, story_text: story_of(model)), effect.none())
            story -> #(Model(..model, story_text: story), effect.none())
          }
        False -> #(model, effect.none())
      }

    Encourage -> encourage(model)

    DismissBubble(gen) ->
      case gen == model.bubble_gen {
        True -> #(Model(..model, bubble: ""), effect.none())
        False -> #(model, effect.none())
      }
  }
}

// Ask for a name. Cancelling leaves the library as it is. An existing name
// opens that drawing; a new name starts from a blank draw function.
fn create_drawing(model: Model) -> #(Model, Effect(Msg)) {
  case string.trim(data.prompt_drawing_name()) {
    "" -> #(model, effect.none())
    name ->
      case list.find(model.library.drawings, fn(drawing) { drawing.name == name }) {
        Ok(_) -> open_drawing(model, name)
        Error(Nil) -> {
          let library = data.add(model.library, name, data.blank_source)
          data.save(library)
          let #(model, draw) =
            paint(Model(..model, library: library), data.blank_source, True)
          #(
            model,
            effect.batch([editor.mount(data.blank_source, SetCode), draw]),
          )
        }
      }
  }
}

// ── View ──────────────────────────────────────────────────────────────────
//
// Two side-by-side panes: the code editor on the left and its rendered output on
// the right. The code column can be hidden to expand the right pane.

pub fn view(model: Model) -> Element(Msg) {
  let app_class = case model.code_open {
    True -> "app"
    False -> "app code-hidden"
  }
  // The code column still exists even when hidden (CSS collapses it) so the
  // mounted CodeMirror editor keeps its state across show/hide.
  html.div([attr.class(app_class)], [
    html.div([attr.class("code-col")], [
      editor.view_panel(ToggleCode),
    ]),
    view_anim(model),
  ])
}

fn view_anim(model: Model) -> Element(Msg) {
  html.div([attr.class("stage")], [
    html.div([attr.class("canvas-area")], [
      view_reveal_code(model),
      html.canvas([attr.id("animation-canvas"), attr.class("canvas")]),
      view_pebble(model),
      view_error(model),
    ]),
    view_controls(model),
  ])
}

// Shape is the integer draw receives, in the documented range [0, 100].
// Speed is a multiple of normal speed and runs below zero so the animation
// can play backward. 1.0 is the rate the canvas starts at.
fn view_controls(model: Model) -> Element(Msg) {
  html.div([attr.class("controls")], [
    view_drawing_menu(model),
    view_slider(
      "shape",
      int.to_string(model.shape_slider),
      "0",
      "100",
      "1",
      "shape-slider",
      SetShape,
    ),
    view_color(model),
    view_slider(
      "speed",
      float.to_string(model.speed),
      "-3",
      "3",
      "0.1",
      "speed-slider",
      SetSpeed,
    ),
  ])
}

// Examples come first, in examples.all order, then any drawings added later.
// The last option asks for a name and creates one.
fn view_drawing_menu(model: Model) -> Element(Msg) {
  let options =
    list.append(
      list.map(model.library.drawings, fn(drawing) {
        html.option(
          [
            attr.value(drawing.name),
            attr.selected(drawing.name == model.library.open),
          ],
          drawing.name,
        )
      }),
      [
        html.option([attr.value(new_drawing)], "New drawing…"),
      ],
    )
  html.label([attr.class("control drawing-picker")], [
    html.span([attr.class("control-label")], [html.text("drawing")]),
    html.select(
      [
        attr.attribute("data-test-id", "drawing-select"),
        attr.value(model.library.open),
        event.on_change(SelectDrawing),
      ],
      options,
    ),
  ])
}

fn view_color(model: Model) -> Element(Msg) {
  html.label([attr.class("control color-control")], [
    html.span([attr.class("control-label")], [html.text("color")]),
    html.input([
      attr.type_("color"),
      attr.value(model.ink),
      attr.attribute("aria-label", "shape color"),
      event.on_input(SetInk),
    ]),
  ])
}

fn view_slider(
  label: String,
  value: String,
  min: String,
  max: String,
  step: String,
  test_id: String,
  on_input: fn(String) -> Msg,
) -> Element(Msg) {
  html.label([attr.class("control")], [
    html.span([attr.class("control-label")], [html.text(label <> " " <> value)]),
    html.input([
      attr.type_("range"),
      attr.min(min),
      attr.max(max),
      attr.step(step),
      attr.value(value),
      attr.attribute("data-test-id", test_id),
      event.on_input(on_input),
    ]),
  ])
}

// Parse and evaluation failures sit over the canvas so the blank drawing has
// an explanation. Nothing is rendered while the current code is valid.
fn view_pebble(model: Model) -> Element(Msg) {
  let mood = case model.output != "" {
    True -> "companion worried"
    False ->
      case model.speed <. 0.0 {
        True -> "companion dizzy"
        False ->
          case model.speed == 0.0 {
            True -> "companion sleepy"
            False -> "companion glad"
          }
      }
  }
  html.div(
    [
      attr.class(mood),
      attr.style("--gaze", int.to_string(model.shape_slider - 50)),
      attr.style("--ink", model.ink),
    ],
    [
      html.button(
        [
          attr.class("companion-body"),
          attr.attribute("title", cast_name(model) <> "'s story"),
          attr.attribute(
            "aria-expanded",
            case model.story_open {
              True -> "true"
              False -> "false"
            },
          ),
          event.on_click(ToggleStory),
        ],
        [view_creature(model)],
      ),
      html.span([attr.class("companion-name")], [html.text(cast_name(model))]),
      view_story(model),
      view_bubble(model),
    ],
  )
}

fn current_look(model: Model) -> Look {
  case model.cast {
    Nobody -> look_of("")
    Somebody(_, look) -> look
  }
}

fn view_creature(model: Model) -> Element(Msg) {
  let look = current_look(model)
  let build = case look.build {
    Tiny -> "build-tiny"
    Small -> "build-small"
    Grown -> "build-grown"
    Tall -> "build-tall"
  }
  let ears = case look.cases {
    0 -> "ears-none"
    1 -> "ears-nubs"
    n if n < 4 -> "ears-pointed"
    _ -> "ears-horns"
  }
  html.span([attr.class("companion-face " <> build <> " " <> ears)], [
    html.span([attr.class("ear left")], []),
    html.span([attr.class("ear right")], []),
    html.span([attr.class("pebble-eye left")], [
      html.span([attr.class("pebble-pupil")], []),
    ]),
    html.span([attr.class("pebble-eye right")], [
      html.span([attr.class("pebble-pupil")], []),
    ]),
    html.span([attr.class("pebble-blush left")], []),
    html.span([attr.class("pebble-blush right")], []),
    html.span([attr.class("pebble-mouth")], []),
    ..spots(look.helpers)
  ])
}

// Each helper function leaves a spot, up to four, so a pile of `fn`s freckles
// the companion without covering its face.
fn spots(helpers: Int) -> List(Element(Msg)) {
  let places = ["spot a", "spot b", "spot c", "spot d"]
  let count = case helpers > 4 {
    True -> 4
    False -> helpers
  }
  list.map(list.take(places, count), fn(class) {
    html.span([attr.class(class)], [])
  })
}

fn view_story(model: Model) -> Element(Msg) {
  case model.story_open {
    False -> element.none()
    True ->
      html.aside([attr.class("pebble-story")], [
        html.p([attr.class("pebble-story-title")], [html.text(cast_name(model))]),
        html.p([], [
          html.text(case model.story_text {
            "" -> "Writing a new story…"
            story -> story
          }),
        ]),
      ])
  }
}

fn view_bubble(model: Model) -> Element(Msg) {
  case model.bubble {
    "" -> element.none()
    text ->
      html.p([attr.class("cheer"), attr.attribute("role", "status")], [
        html.text(text),
      ])
  }
}

fn view_error(model: Model) -> Element(Msg) {
  case model.output {
    "" -> element.none()
    message ->
      html.pre(
        [attr.class("output"), attr.attribute("role", "alert")],
        [html.text(message)],
      )
  }
}

// The button that brings the code column back, overlaid on the top-left of the
// right pane. Nothing is rendered while the column is already showing (its own
// header holds the button that hides it).
fn view_reveal_code(model: Model) -> Element(Msg) {
  case model.code_open {
    True -> element.none()
    False ->
      html.button(
        [
          attr.class("icon-btn reveal-code"),
          attr.attribute("title", "Show code"),
          event.on_click(ToggleCode),
        ],
        [html.text("⟩")],
      )
  }
}

// ── Main ───────────────────────────────────────────────────────────────────────

pub fn main() -> Nil {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
