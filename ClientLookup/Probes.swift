// JavaScript that runs inside the web pages (same logic as the Scriptable version).
// Functions: pageIsVerification, tpsNamesProbe, tpsProfileProbe, sceFillProbe, sceDescribeProbe.

enum Probes {
    static let library = #"""
function pageIsVerification() {
  const title = document.title || "";
  const body = document.body ? document.body.innerText : "";
  const re = /captcha|verify (you are|that you are) (a )?human|are you a robot|just a moment|press (&|and) hold|security check|checking your browser/i;
  if (document.querySelector('iframe[src*="captcha"], iframe[src*="challenges.cloudflare"], #challenge-form, .g-recaptcha, .h-captcha, [data-sitekey], #px-captcha')) return true;
  return re.test(title) || (re.test(body) && body.length < 4000);
}

function tpsNamesProbe() {
  const body = document.body ? document.body.innerText : "";
  if (/could not find any records|no records found|0 records found|we found no/i.test(body)) return { state: "no_results" };
  const cards = Array.from(document.querySelectorAll("[data-detail-link]"));
  if (!cards.length) return { state: "loading" };
  const people = [];
  const seen = new Set();
  for (const c of cards) {
    const link = c.getAttribute("data-detail-link");
    if (!link || seen.has(link)) continue;
    seen.add(link);
    const nameEl = c.querySelector(".h4, h2, h3, .content-header");
    const name = (nameEl ? nameEl.innerText : c.innerText.split("\n")[0]).trim();
    const lines = c.innerText.split("\n").map((s) => s.trim()).filter(Boolean)
      .filter((s) => s !== name && !/^view details$/i.test(s));
    people.push({ name, info: lines.slice(0, 3).join(" · "), url: new URL(link, location.origin).href });
  }
  return people.length ? { state: "ready", people } : { state: "loading" };
}

function tpsProfileProbe() {
  const body = document.body ? document.body.innerText : "";
  let sel = 'a[href*="/find/phone/"]';
  let anchors = Array.from(document.querySelectorAll(sel));
  if (!anchors.length) { sel = '[itemprop="telephone"]'; anchors = Array.from(document.querySelectorAll(sel)); }
  if (!anchors.length && (document.readyState !== "complete" || body.length < 500)) return { state: "loading" };
  const phones = [];
  const seen = new Set();
  for (const a of anchors) {
    const num = (a.innerText || "").trim();
    const digits = num.replace(/\D/g, "");
    if (digits.length < 10 || seen.has(digits)) continue;
    seen.add(digits);
    // Climb to the largest ancestor that still holds only this one phone.
    let box = a;
    while (box.parentElement && box.parentElement !== document.body &&
           box.parentElement.querySelectorAll(sel).length <= 1) box = box.parentElement;
    const t = box.innerText || "";
    const type = (t.match(/\b(Wireless|Mobile|Landline|VoIP)\b/i) || [])[1] || "Unknown";
    const last = (t.match(/Last reported\s+([A-Za-z]{3,9}\.?\s+\d{4})/i) || [])[1] || "";
    phones.push({ number: num, type, last });
  }
  const emails = Array.from(new Set(
    (body.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi) || [])
      .map((e) => e.toLowerCase())
      .filter((e) => !/truepeoplesearch|example\.com/.test(e))
  ));
  return { state: "ready", phones, emails };
}

// Fills SCE "Lookup by Account Holder". NEVER clicks Continue/submit.
function sceFillProbe(ARGS) {
  const FORBIDDEN = /continue|submit|next|sign\s*in|log\s*in|send|verify/i;
  const safeClick = (el) => {
    if (!el) return false;
    const txt = (el.innerText || el.value || el.getAttribute("aria-label") || "").trim();
    if (el.type === "submit" || FORBIDDEN.test(txt)) return false;
    el.click();
    return true;
  };
  const visible = (el) => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const labelOf = (el) => {
    const t = [el.getAttribute("aria-label"), el.placeholder, el.name, el.id, el.value,
               el.getAttribute("formcontrolname")];
    if (el.id) {
      const l = document.querySelector(`label[for="${CSS.escape(el.id)}"]`);
      if (l) t.push(l.innerText);
    }
    const wrap = el.closest("label");
    if (wrap) t.push(wrap.innerText);
    const lb = el.getAttribute("aria-labelledby");
    if (lb) lb.split(/\s+/).forEach((id) => { const n = document.getElementById(id); if (n) t.push(n.innerText); });
    return t.filter(Boolean).join(" ").toLowerCase();
  };
  const setVal = (el, v) => {
    el.focus();
    const proto = el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, v);
    for (const ev of ["input", "change", "blur"]) el.dispatchEvent(new Event(ev, { bubbles: true }));
  };

  // 1. Cookie banner → decline optional.
  const decline = Array.from(document.querySelectorAll("button, a"))
    .find((b) => visible(b) && /decline optional cookies|reject all/i.test(b.innerText || ""));
  if (decline) { safeClick(decline); return { state: "retry" }; }
  const ot = document.querySelector("#onetrust-reject-all-handler");
  if (ot && visible(ot)) { safeClick(ot); return { state: "retry" }; }

  const textInputs = () => Array.from(document.querySelectorAll(
    'input:not([type=hidden]):not([type=radio]):not([type=checkbox]):not([type=submit]):not([type=button]), textarea'
  )).filter(visible);
  const find = (re, not) => textInputs().find((i) => { const l = labelOf(i); return re.test(l) && !(not && not.test(l)); });

  let first = find(/first\s*name|first_?name|fname/);
  let last = find(/last\s*name|last_?name|lname|surname/);

  // 2. Open the "Lookup by Account Holder" option if the fields aren't shown yet.
  if (!first || !last) {
    const opt = Array.from(document.querySelectorAll("button, a, label, [role=tab], [role=radio], input[type=radio], span, div"))
      .filter((e) => visible(e) && /account\s*holder/i.test(e.innerText || labelOf(e)))
      .sort((a, b) => (a.innerText || "").length - (b.innerText || "").length)[0];
    if (opt && !opt.dataset.clFilled) { opt.dataset.clFilled = "1"; safeClick(opt); return { state: "retry" }; }
    return { state: "retry", why: "name fields not found" };
  }

  setVal(first, ARGS.first);
  setVal(last, ARGS.last);

  // 3. Choose Phone or Email by the radio's VISIBLE text ("Email" / "Phone").
  //    (Hidden names like "lookupType" must not decide anything.)
  const humanLabel = (el) => {
    const parts = [];
    if (el.id) { const l = document.querySelector(`label[for="${CSS.escape(el.id)}"]`); if (l) parts.push(l.innerText); }
    const wrap = el.closest("label"); if (wrap) parts.push(wrap.innerText);
    if (el.getAttribute("aria-label")) parts.push(el.getAttribute("aria-label"));
    if (el.getAttribute("role") === "radio") parts.push(el.innerText || "");
    if (!parts.join("").trim()) {
      let sib = el.nextSibling;
      while (sib && !(sib.textContent || "").trim()) sib = sib.nextSibling;
      if (sib) parts.push(sib.textContent);
      const par = el.parentElement;
      if (par && (par.innerText || "").length < 40) parts.push(par.innerText);
    }
    if (!parts.join("").trim()) parts.push(el.value || "");
    return parts.join(" ").replace(/\s+/g, " ").trim().toLowerCase();
  };
  const isChecked = (r) => r.checked || r.getAttribute("aria-checked") === "true";
  const allRadios = (root) => Array.from(root.querySelectorAll('input[type=radio], [role=radio]'));
  const wantExact = ARGS.method === "Phone" ? /^\W*phone(\s*number)?\W*$/ : /^\W*e-?mail(\s*address)?\W*$/;
  const wantLoose = ARGS.method === "Phone" ? /\bphone\b/ : /\be-?mail\b/;
  const pickRadio = (root) => {
    const rs = allRadios(root);
    return rs.find((r) => wantExact.test(humanLabel(r))) ||
           rs.find((r) => wantLoose.test(humanLabel(r)) && !/lookup by|account/.test(humanLabel(r)));
  };
  // Scope = smallest block around the name fields that holds the Email/Phone radios.
  let scope = last.parentElement;
  while (scope && scope !== document.body && !pickRadio(scope)) scope = scope.parentElement;
  if (!scope) scope = document.body;
  const radio = pickRadio(scope);
  if (radio && !isChecked(radio)) {
    const tries = Number(radio.dataset.clTries || 0);
    if (tries >= 4) return { state: "retry", why: `couldn't select ${ARGS.method}` };
    radio.dataset.clTries = String(tries + 1);
    const lab = (radio.id && document.querySelector(`label[for="${CSS.escape(radio.id)}"]`)) || radio.closest("label");
    // Rotate through click targets: the radio, its label, then its wrapper.
    const targets = [radio, lab, radio.parentElement].filter(Boolean);
    const target = targets[tries % targets.length];
    target.click();
    if (target === radio && !isChecked(radio)) {
      radio.checked = true;
      radio.dispatchEvent(new Event("input", { bubbles: true }));
      radio.dispatchEvent(new Event("change", { bubbles: true }));
    }
    return { state: "retry" };
  }
  const select = Array.from(scope.querySelectorAll("select")).filter(visible)
    .find((s) => Array.from(s.options).some((o) => wantLoose.test(o.text.toLowerCase())));
  if (select) {
    const o = Array.from(select.options).find((o) => wantLoose.test(o.text.toLowerCase()));
    if (select.value !== o.value) {
      select.value = o.value;
      select.dispatchEvent(new Event("change", { bubbles: true }));
      return { state: "retry" };
    }
  }

  // 4. Value box: the first text box AFTER the radios (it often has no label),
  //    falling back to tel/email type or label matches.
  const nameRe = /first|last|fname|lname|surname/;
  const digitsOf = (x) => String(x || "").replace(/\D/g, "");
  const others = textInputs().filter((i) => i !== first && i !== last);
  const anchor = radio || last;
  const after = others.find((i) => anchor.compareDocumentPosition(i) & Node.DOCUMENT_POSITION_FOLLOWING);
  const byType = ARGS.method === "Phone"
    ? (others.find((i) => i.type === "tel") || others.find((i) => /phone|mobile|tel/.test(labelOf(i)) && !nameRe.test(labelOf(i))))
    : (others.find((i) => i.type === "email") || others.find((i) => /e-?mail/.test(labelOf(i)) && !nameRe.test(labelOf(i))));
  const valueEl = after || byType;
  if (!valueEl) return { state: "retry", why: ARGS.method + " field not found" };

  if (ARGS.method === "Email") {
    setVal(valueEl, ARGS.value);
    first.scrollIntoView({ block: "center" });
    return { state: "filled", filled: { first: first.value, last: last.value, value: valueEl.value } };
  }

  // Phone: handle 3 split boxes, plain boxes, and masked "(___) ___-____" boxes.
  const d = digitsOf(ARGS.value).slice(-10);
  const all = textInputs();
  const idx = all.indexOf(valueEl);
  const trio = all.slice(idx, idx + 3);
  if (trio.length === 3 && trio[0].maxLength === 3 && trio[1].maxLength === 3 && trio[2].maxLength === 4) {
    setVal(trio[0], d.slice(0, 3)); setVal(trio[1], d.slice(3, 6)); setVal(trio[2], d.slice(6));
    first.scrollIntoView({ block: "center" });
    return { state: "filled", filled: { first: first.value, last: last.value, value: trio.map((t) => t.value).join("") } };
  }
  const typeIn = (el, text) => {
    setVal(el, "");
    for (const ch of text) {
      const k = { key: ch, code: "Digit" + ch, keyCode: ch.charCodeAt(0), which: ch.charCodeAt(0), bubbles: true };
      el.dispatchEvent(new KeyboardEvent("keydown", k));
      el.dispatchEvent(new KeyboardEvent("keypress", k));
      const proto = HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, "value").set.call(el, el.value + ch);
      el.dispatchEvent(new InputEvent("input", { data: ch, inputType: "insertText", bubbles: true }));
      el.dispatchEvent(new KeyboardEvent("keyup", k));
    }
    el.dispatchEvent(new Event("change", { bubbles: true }));
    el.dispatchEvent(new Event("blur", { bubbles: true }));
  };
  const attempts = [
    () => setVal(valueEl, d),
    () => setVal(valueEl, `(${d.slice(0, 3)}) ${d.slice(3, 6)}-${d.slice(6)}`),
    () => setVal(valueEl, `${d.slice(0, 3)}-${d.slice(3, 6)}-${d.slice(6)}`),
    () => typeIn(valueEl, d),
  ];
  for (const tryIt of attempts) {
    tryIt();
    if (digitsOf(valueEl.value).endsWith(d)) break;
  }
  first.scrollIntoView({ block: "center" });
  return { state: "filled", filled: { first: first.value, last: last.value, value: valueEl.value } };
}

// Lists the form's fields (labels/types only, never values) so a broken
// fill can be diagnosed.
function sceDescribeProbe() {
  const out = [];
  document.querySelectorAll("input, select, textarea, [role=radio]").forEach((el) => {
    if (el.type === "hidden") return;
    const lab = el.id && document.querySelector(`label[for="${CSS.escape(el.id)}"]`);
    out.push([el.tagName.toLowerCase(), el.type || el.getAttribute("role") || "", el.name || "", el.id || "",
      el.getAttribute("aria-label") || "", el.placeholder || "", lab ? lab.innerText.trim() : "",
      el.maxLength > 0 ? "max" + el.maxLength : "", (el.offsetWidth || el.offsetHeight) ? "visible" : "hidden"].join(" | "));
  });
  return { state: "ok", fields: out.slice(0, 60) };
}
"""#
}
