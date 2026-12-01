// Schedule a one-shot callback. The app uses this for Pebble's encouragement
// bubbles, which appear and leave on their own.
export function later(ms, callback) {
  setTimeout(callback, ms);
}

// A new backstory each time the card opens. The call matches the OpenAI chat
// format and needs no key, so the public page can make it. A random id asks
// for a different telling each opening. An empty string means the app should
// show its own story instead.
export function writeStory(name, kind, callback) {
  const id = Math.random().toString(36).slice(2);
  const prompt =
    `Write a fresh two-sentence backstory for a small drawing companion named ${name}. ${kind} ` +
    `Whimsical and specific. No title and no quotation marks. id ${id}`;
  fetch("https://api.apiaifree.com/v1/chat/completions", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      model: "free-ai",
      messages: [{ role: "user", content: prompt }],
    }),
  })
    .then((response) => (response.ok ? response.json() : Promise.reject()))
    .then((data) => {
      const story = (data?.choices?.[0]?.message?.content ?? "").trim();
      callback(story);
    })
    .catch(() => callback(""));
}
