// Schedule a one-shot callback. The app uses this for Pebble's encouragement
// bubbles, which appear and leave on their own.
export function later(ms, callback) {
  setTimeout(callback, ms);
}
