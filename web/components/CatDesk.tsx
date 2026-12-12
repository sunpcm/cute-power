"use client";

import { useEffect, useRef, useState } from "react";
import { PawPrint, Sparkles } from "lucide-react";
import { TrialInput } from "@/renderer/trial";

function DeskScene() {
  return <svg viewBox="0 0 600 460" fill="none" aria-hidden className="desk-scene">
    <defs>
      <g id="twinkle" fill="#ffc63d" stroke="#42281f" strokeWidth="3" strokeLinejoin="round">
        <path d="M0-24Q3-4 18 0Q3 3 0 24Q-4 3-18 0Q-3-4 0-24Z"/>
      </g>
      <g id="print" fill="currentColor">
        <path d="M-18 4Q0-21 18 4C32 27 8 20 0 19C-9 20-32 27-18 4Z"/>
        <ellipse cx="-25" cy="-7" rx="7" ry="10" transform="rotate(-34 -25 -7)"/>
        <ellipse cx="-10" cy="-21" rx="7" ry="10" transform="rotate(-13 -10 -21)"/>
        <ellipse cx="10" cy="-21" rx="7" ry="10" transform="rotate(13 10 -21)"/>
        <ellipse cx="25" cy="-7" rx="7" ry="10" transform="rotate(34 25 -7)"/>
      </g>
      <g id="mitten" stroke="#301f1f" strokeWidth="4" strokeLinecap="round">
        <path d="M-29 0C-30-35 27-35 29 0C34 33-31 36-29 0Z" fill="#423230"/>
        <path d="M-10 21l2-11m16 11V11"/>
        <path d="M-17-12q5-5 12-5" stroke="#705550"/>
      </g>
    </defs>
    <path fill="#ffedc9" d="M72 392C-26 273 78 99 221 92C326 87 310 25 414 67C517 108 605 283 525 390Z"/>
    <ellipse fill="#f7d7ab" cx="300" cy="398" rx="286" ry="24"/>
    <path stroke="#e7a56c" strokeWidth="3" strokeLinecap="round" d="M18 392h564m-502 18h24m389 1h63"/>
    <use href="#print" color="#f69848" transform="translate(104 150) rotate(-26) scale(.75)"/>
    <use href="#print" color="#f48a81" transform="translate(64 201) rotate(-6) scale(.48)"/>
    <use href="#twinkle" transform="translate(157 85) rotate(-13)"/>
    <use href="#twinkle" transform="translate(129 54) scale(.48)"/>
    <use href="#twinkle" transform="translate(469 129) rotate(12) scale(1.17)"/>
    <use href="#twinkle" transform="translate(511 104) scale(.5)"/>
    <path d="M410 69Q399 45 418 45Q426 44 430 55C442 32 475 59 421 80Z" fill="#fb827b" stroke="#402922" strokeWidth="3"/>
    <g stroke="#392724" strokeLinecap="round" strokeLinejoin="round">
      <path d="M472 297C583 319 588 219 538 211C511 207 505 234 525 237" strokeWidth="41"/>
      <path d="M472 297C583 319 588 219 538 211C511 207 505 234 525 237" stroke="#493532" strokeWidth="32"/>
      <path d="M548 249l26 6m-36 12 16 20" stroke="#362421" strokeWidth="8"/>
      <g className="desk-kitty">
        <path fill="#423230" strokeWidth="5" d="M200 202Q169 175 188 111C186 91 182 25 197 24Q211 19 252 62Q288 49 336 62C366 31 392 9 398 34Q405 53 401 105Q432 174 392 205Z"/>
        <path fill="#f68d7b" d="M202 91Q196 54 202 41Q212 45 236 69Q218 74 202 91M354 69Q374 45 385 42Q390 61 386 89Q375 76 354 69"/>
        <path d="M266 63q3 16 9 18m16-21 1 22m24-21-6 17" stroke="#302320" strokeWidth="8"/>
        <path d="M270 58l-10-15m20 11-2-12" strokeWidth="4"/>
        {[245,346].map(x => <g key={x} className="desk-eyes">
          <ellipse cx={x} cy="124" rx="29" ry="32" fill="#ffd068" strokeWidth="4"/>
          <ellipse cx={x + 2} cy="128" rx="17" ry="23" fill="#2c201f"/>
          <circle cx={x + 10} cy="117" r="6.5" fill="#fff" stroke="none"/>
          <circle cx={x - 5} cy="136" r="3.2" fill="#fff8e9" stroke="none"/>
        </g>)}
        <g fill="#f99388" stroke="none">
          <ellipse cx="213" cy="151" rx="13" ry="6"/><ellipse cx="378" cy="151" rx="13" ry="6"/>
          <path d="M287 137Q284 131 295 131T303 137L295 144Z"/>
        </g>
        <path d="M295 144q-8 12-15 3m15-3q8 12 15 3" stroke="#ffedd5" strokeWidth="3.2"/>
        <path d="M198 138l-37-9m36 21-41 7m236-18 37-11m-35 22 42 4" strokeWidth="4"/>
      </g>
      <path d="M77 227Q65 214 59 213M66 238Q49 229 36 234" strokeWidth="4"/>
      <g fill="#fffaf1" strokeWidth="3.6">
        <defs><g id="props" stroke="#392724" strokeLinecap="round" strokeLinejoin="round" fill="#fffaf1" strokeWidth="3.6">
        <g transform="translate(-10 0)">
        <path d="M50 390L37 337H109L99 390Q70 400 50 390Z" fill="#f58854"/>
        <rect x="31" y="328" width="84" height="17" rx="6" fill="#ffb16e"/>
        <path d="M68 328C35 333 8 289 14 281C25 269 55 286 68 315C40 231 91 222 80 294C103 262 127 279 84 328Z" fill="#88b893"/>
        <path d="M68 324L39 299m33 24-7-46" strokeWidth="2.5"/>
        <path d="M56 369q13 14 28-1" strokeWidth="3"/>
        </g>
        <g transform="translate(25 4)">
        <path d="M533 335c59-9 57 53-3 48v-15c37 4 37-24 4-17Z"/>
        <path d="M467 328Q504 318 545 328L538 383Q536 401 483 393Q470 392 467 328Z" fill="#ffbf45"/>
        <ellipse cx="506" cy="329" rx="39" ry="8" fill="#fff7de"/>
        <path d="M476 333q28-10 60 0" fill="#976145" stroke="none"/>
        <path d="M508 309q-13-10 0-17t0-18m15 35q-5-6 0-10" stroke="#bc784c" strokeWidth="3"/>
        <use href="#print" color="#8f4428" stroke="none" transform="translate(504 367) scale(.55) rotate(16)"/>
        </g>
        </g></defs>
        <path d="M189 388H406L447 426V436Q447 442 435 442H162Q151 442 152 433V425Z" fill="#e0975f"/>
        <path d="M189 384H406L446 421Q452 430 439 430H161Q146 430 155 421Z" fill="#fff6e0"/>
      </g>
      <g fill="#eab885" strokeWidth="1.8">
        {Array.from({ length: 11 }, (_, i) => <path key={i} d={`M${194+i*19} 392h13l${i-5} 9h-15Z`}/>)}
        <path d="M180 408h24l-5 12h-31ZM211 408h21l-3 12h-23ZM239 408h122l6 12H234ZM370 408h30l7 12h-33Z"/>
        <path d="M406 408h15l12 12h-19Z" fill="#ef7659"/>
      </g>
    </g>
  </svg>;
}

export default function CatDesk() {
  const input = useRef<HTMLInputElement>(null);
  const trial = useRef(new TrialInput());
  const last = useRef(0);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const [hits, setHits] = useState(0);
  const [tick, setTick] = useState(0);
  const [demo, setDemo] = useState(false);
  useEffect(() => () => clearTimeout(timer.current), []);

  function commit() {
    const now = performance.now();
    const reset = now - last.current > 2000;
    last.current = now;
    setHits(n => reset ? 1 : Math.min(n + 1, 8));
    setTick(n => n + 1);
    clearTimeout(timer.current);
    timer.current = setTimeout(() => setHits(0), 2001);
  }

  return <div className={"desk" + (hits === 8 || demo ? " desk-pop" : "")}>
    <DeskScene />
    <div className="desk-window" onClick={() => input.current?.focus()}>
      <div className="desk-bar"><i/><i/><i/><span>试打窗口</span></div>
      <div className="desk-input">
        <input ref={input} aria-label="试打" placeholder="在这里敲几个字…" maxLength={100}
          autoComplete="off" autoCorrect="off" spellCheck={false}
          translate="no" autoCapitalize="off"
          onCompositionStart={() => trial.current.begin()}
          onCompositionEnd={e => { if (trial.current.finish(Boolean(e.data))) commit(); }}
          onInput={e => {
            const event = e.nativeEvent as InputEvent;
            if (trial.current.input(event.inputType, event.isComposing) === "text") commit();
          }} />
        {tick > 0 && <span key={tick} className="desk-float" aria-hidden>
          <PawPrint size="1.6em" fill="currentColor" />
        </span>}
      </div>
      <div className="desk-controls">
        <span className="desk-progress" aria-label={`连击 ${hits} / 8`} role="img">
          {Array.from({ length: 8 }, (_, i) => <i key={i} data-active={i < hits} />)}
        </span>
        <button type="button" onClick={e => {
          e.stopPropagation();
          setDemo(true);
          setTick(n => n + 1);
          input.current?.focus();
        }} onAnimationEnd={() => setDemo(false)} data-playing={demo}>
          <Sparkles size="1.15em"/>演示探头
        </button>
      </div>
    </div>
    <svg viewBox="0 0 600 460" className="desk-front" aria-hidden>
      <use href="#props"/>
      <use href="#mitten" transform="translate(205 181) rotate(-10)"/>
      <use href="#mitten" transform="translate(380 181) rotate(10)"/>
      <use href="#twinkle" transform="translate(546 155) scale(.66)"/>
    </svg>
  </div>;
}
