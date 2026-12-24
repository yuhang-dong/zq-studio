"use strict";

// The HTML keeps native audio controls and both sets of samples without JS.
const listen = document.querySelector("#listen");
const players = Array.from(listen.querySelectorAll(".player"));
const selector = listen.querySelector(".selector");
const tabs = Array.from(selector.querySelectorAll("button"));
const languages = document.querySelector("#languages");
let active = null;
let frame = null;

function clock(seconds) {
  const t = Math.max(0, Math.round(seconds));
  return String(Math.floor(t / 60)) + ":" + String(t % 60).padStart(2, "0");
}

function stopAll(except) {
  for (const row of players) {
    const audio = row.querySelector("audio");
    if (audio !== except) audio.pause();
  }
}

function setup(row) {
  const audio = row.querySelector("audio");
  const button = row.querySelector("button");
  const timeline = row.querySelector(".timeline");
  const seek = row.querySelector("input");
  const time = row.querySelector("time");
  const error = row.querySelector('[role="alert"]');
  const length = Number(seek.max);
  const state = (playing) => {
    row.classList.toggle("playing", playing);
    const verb = playing ? listen.dataset.pause : listen.dataset.play;
    button.setAttribute("aria-label", verb + " " + row.dataset.name);
  };
  function draw() {
    const position = audio.ended ? 0 : audio.currentTime;
    const ratio = Math.min(1, position / length);
    seek.value = String(position);
    seek.setAttribute("aria-valuetext", clock(position) + " / " + clock(length));
    timeline.style.setProperty("--played", (100 * ratio) + "%");
    time.textContent = position > 0 ? clock(position) : clock(length);
  }
  function animate() {
    if (active !== audio) return;
    draw();
    frame = requestAnimationFrame(animate);
  }
  function idle() {
    state(false);
    if (active === audio) {
      cancelAnimationFrame(frame);
      active = null;
    }
    draw();
  }
  function failed() {
    idle();
    error.hidden = false;
  }
  button.addEventListener("click", async () => {
    if (!audio.paused) {
      audio.pause();
      return;
    }
    stopAll(audio);
    error.hidden = true;
    if (audio.error) audio.load();
    if (audio.ended) audio.currentTime = 0;
    try {
      await audio.play();
    } catch (reason) {
      if (reason.name !== "AbortError") failed();
    }
  });
  audio.addEventListener("play", () => {
    if (row.closest(".audition").hidden || audio.paused) {
      audio.pause();
      return;
    }
    cancelAnimationFrame(frame);
    active = audio;
    state(true);
    animate();
  });
  audio.addEventListener("pause", idle);
  audio.addEventListener("ended", idle);
  audio.addEventListener("error", failed);
  audio.addEventListener("seeked", draw);
  seek.addEventListener("input", () => {
    const position = Number(seek.value);
    audio.currentTime = position;
    timeline.style.setProperty("--played", (100 * position / length) + "%");
    time.textContent = clock(position);
  });
  audio.controls = false;
  audio.hidden = true;
  button.hidden = false;
  timeline.hidden = false;
  draw();
}

function choose(language) {
  stopAll();
  for (const tab of tabs) {
    const selected = tab.dataset.set === language;
    tab.setAttribute("aria-pressed", String(selected));
    document.getElementById(tab.getAttribute("aria-controls")).hidden = !selected;
  }
}

players.forEach(setup);
tabs.forEach((tab) => tab.addEventListener("click", () => choose(tab.dataset.set)));
choose(listen.dataset.default);
selector.hidden = false;
window.addEventListener("pagehide", () => stopAll());

document.addEventListener("click", (event) => {
  if (!languages.contains(event.target)) languages.open = false;
});
languages.addEventListener("keydown", (event) => {
  if (event.key === "Escape") {
    languages.open = false;
    languages.querySelector("summary").focus();
  }
});
languages.addEventListener("focusout", (event) => {
  if (event.relatedTarget && !languages.contains(event.relatedTarget)) languages.open = false;
});

const copy = document.querySelector("#copy");
const promptText = document.querySelector("blockquote");
const label = copy.querySelector("span");
const original = label.textContent;
let clearLabel;
copy.hidden = false;
copy.addEventListener("click", async () => {
  clearTimeout(clearLabel);
  try {
    await navigator.clipboard.writeText(promptText.textContent);
    label.textContent = copy.dataset.copied;
  } catch {
    label.textContent = copy.dataset.error;
    const selection = window.getSelection();
    if (selection) selection.selectAllChildren(promptText);
  }
  clearLabel = setTimeout(() => { label.textContent = original; }, 3500);
});
