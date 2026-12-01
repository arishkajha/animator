//// Convert each shape into a list of points called a RenderPath.

import gleam/list
import shape.{type Path, type Point, Face, Line, Point}

/// One path as canvas.mjs setDrawing consumes it (field by field): the
/// polyline, stroke colour/width, and the start and end times (in tenths of a second)
/// between which the reveal runs — so the renderer's clock needs no shape
/// knowledge.
pub type RenderPath {
  RenderPath(
    points: List(Point),
    thickness: Float,
    color: String,
    start: Float,
    end: Float,
  )
}

// ── The canvas (canvas.mjs) ───────────────────────────────────────────────────

/// Replace the drawing being animated in the page's
/// `<canvas id="animation-canvas">` element. If that element doesn't appear within
/// about 10 seconds, this logs an error to the browser console. This keeps the
/// current time, so a drawing that replaces a finished one appears complete. To
/// animate it from the start, also call reset_clock.
@external(javascript, "./canvas.mjs", "setDrawing")
pub fn set_drawing(paths: List(RenderPath)) -> Nil

/// Set the animation's speed, as a multiple of its normal speed: 1.0 is normal and
/// is where it starts, 0.0 pauses, and a negative rate plays it backward.
/// Time stops at the start of the drawing and when its last path finishes, so
/// playing a finished drawing again takes a call to reset_clock.
@external(javascript, "./canvas.mjs", "setSpeed")
pub fn set_speed(rate: Float) -> Nil

/// Jump the animation back to its start, where the canvas is empty.
@external(javascript, "./canvas.mjs", "resetClock")
pub fn reset_clock() -> Nil

/// One user path may become several strokes. A line is a single stroke in `color`.
/// A face uses that same colour for the head, blush, and smile. The eyes stay light
/// and the pupils stay dark so the face is still readable.
pub fn render_path(path: Path, color: String) -> List(RenderPath) {
  case path.shape {
    Line(a, b) -> [
      RenderPath([a, b], path.thickness, color, path.start, path.end),
    ]
    Face(center, size, gaze) -> render_face(center, size, gaze, color, path)
  }
}

// Unit circle, y positive downward to match the canvas. The ring repeats the
// first point so the polyline closes.
fn unit_circle() -> List(#(Float, Float)) {
  [
    #(1.0, 0.0),
    #(0.924, 0.383),
    #(0.707, 0.707),
    #(0.383, 0.924),
    #(0.0, 1.0),
    #(-0.383, 0.924),
    #(-0.707, 0.707),
    #(-0.924, 0.383),
    #(-1.0, 0.0),
    #(-0.924, -0.383),
    #(-0.707, -0.707),
    #(-0.383, -0.924),
    #(0.0, -1.0),
    #(0.383, -0.924),
    #(0.707, -0.707),
    #(0.924, -0.383),
  ]
}

fn ring(cx: Float, cy: Float, rx: Float, ry: Float) -> List(Point) {
  let pts =
    list.map(unit_circle(), fn(unit) {
      let #(x, y) = unit
      Point(cx +. x *. rx, cy +. y *. ry)
    })
  case pts {
    [first, ..] -> list.append(pts, [first])
    [] -> []
  }
}

fn clamp_gaze(gaze: Float) -> Float {
  case gaze <. -100.0 {
    True -> -100.0
    False ->
      case gaze >. 100.0 {
        True -> 100.0
        False -> gaze
      }
  }
}

fn render_face(
  center: Point,
  size: Float,
  gaze: Float,
  color: String,
  path: Path,
) -> List(RenderPath) {
  case size <=. 0.0 {
    True -> []
    False -> {
      let look = clamp_gaze(gaze) /. 100.0 *. size *. 0.07
      let stroke = path.thickness
      let feature = case stroke <. 2.0 {
        True -> 2.0
        False -> stroke
      }
      let eye_y = center.y -. size *. 0.12
      let left_x = center.x -. size *. 0.34
      let right_x = center.x +. size *. 0.34
      let blush_y = center.y +. size *. 0.1
      [
        stroke_of(
          ring(center.x, center.y, size, size),
          stroke,
          color,
          path,
        ),
        stroke_of(
          ring(left_x, eye_y, size *. 0.16, size *. 0.2),
          feature,
          "#fffaf3",
          path,
        ),
        stroke_of(
          ring(right_x, eye_y, size *. 0.16, size *. 0.2),
          feature,
          "#fffaf3",
          path,
        ),
        stroke_of(
          ring(left_x +. look, eye_y, size *. 0.06, size *. 0.06),
          feature,
          "#3a2a4a",
          path,
        ),
        stroke_of(
          ring(right_x +. look, eye_y, size *. 0.06, size *. 0.06),
          feature,
          "#3a2a4a",
          path,
        ),
        stroke_of(
          [
            Point(left_x -. size *. 0.22, blush_y),
            Point(left_x -. size *. 0.08, blush_y),
          ],
          feature,
          color,
          path,
        ),
        stroke_of(
          [
            Point(right_x +. size *. 0.08, blush_y),
            Point(right_x +. size *. 0.22, blush_y),
          ],
          feature,
          color,
          path,
        ),
        stroke_of(
          [
            Point(center.x -. size *. 0.28, center.y +. size *. 0.18),
            Point(center.x -. size *. 0.16, center.y +. size *. 0.34),
            Point(center.x, center.y +. size *. 0.4),
            Point(center.x +. size *. 0.16, center.y +. size *. 0.34),
            Point(center.x +. size *. 0.28, center.y +. size *. 0.18),
          ],
          feature,
          color,
          path,
        ),
      ]
    }
  }
}

fn stroke_of(
  points: List(Point),
  thickness: Float,
  color: String,
  path: Path,
) -> RenderPath {
  RenderPath(points, thickness, color, path.start, path.end)
}
