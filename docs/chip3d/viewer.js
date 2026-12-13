const viewer = document.getElementById("package");
const mould = document.getElementById("mould");
const flip = document.getElementById("flip");
const reset = document.getElementById("reset");
const select = document.getElementById("pins");
const details = document.getElementById("pin-details");
const fallback = document.getElementById("fallback");
const status = document.getElementById("load-status");
const initialOrbit = "-22deg 35deg auto";
const sideNames = {N: "North", E: "East", S: "South", W: "West"};
const hotspots = new Map();

let lidMaterials = [];
let lidHidden = false;

function setLid(hidden) {
  lidHidden = hidden;
  for (const {material, colour} of lidMaterials) {
    material.pbrMetallicRoughness.setBaseColorFactor([...colour.slice(0, 3), hidden ? 0 : colour[3]]);
    material.setAlphaMode(hidden ? "MASK" : "OPAQUE");
    if (hidden) material.setAlphaCutoff(0.5);
  }
  mould.setAttribute("aria-pressed", String(hidden));
  mould.textContent = hidden ? "Show mould" : "Hide mould";
  const ep = hotspots.get("EP");
  if (ep) ep.hidden = !hidden;
}

function showPin(pin) {
  select.value = pin ? pin.pin : "";
  for (const [number, button] of hotspots) {
    button.setAttribute("aria-pressed", String(pin?.pin === number));
  }
  if (!pin) {
    const prompt = document.createElement("p");
    prompt.textContent = "Choose a pin or the exposed pad.";
    details.replaceChildren(prompt);
    return;
  }
  const heading = document.createElement("h2");
  const exposedPad = pin.pin === "EP";
  heading.textContent = exposedPad ? "Exposed pad" : `Pin ${pin.pin} · ${pin.signal}`;
  const direction = document.createElement("p");
  direction.textContent = exposedPad ? pin.direction : `${sideNames[pin.side]} · ${pin.direction}`;
  details.replaceChildren(heading, direction);
  if (pin.notes) {
    const note = document.createElement("p");
    note.textContent = pin.notes;
    details.append(note);
  }
}

async function loadPins() {
  const response = await fetch("pins.json");
  if (!response.ok) throw new Error("Pin data could not be loaded");
  const pins = await response.json();
  const list = document.createDocumentFragment();
  for (const pin of pins) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "hotspot";
    const exposedPad = pin.pin === "EP";
    button.slot = exposedPad ? "hotspot-ep" : `hotspot-pin-${pin.pin}`;
    button.dataset.position = pin.position.map(value => `${value.toFixed(7)}m`).join(" ");
    button.title = exposedPad ? pin.notes : `Pin ${pin.pin} · ${pin.signal} · ${pin.direction}`;
    if (exposedPad) {
      button.hidden = !lidHidden;
      button.dataset.normal = "0 1 0";
    }
    button.setAttribute("aria-label", button.title);
    button.setAttribute("aria-pressed", "false");
    button.addEventListener("click", () => showPin(pin));
    hotspots.set(pin.pin, button);
    list.append(button);
    select.add(new Option(exposedPad ? "EP · Exposed pad (GND)" : `${pin.pin} · ${pin.signal}`, pin.pin));
  }
  viewer.append(list);
  select.disabled = false;
  select.addEventListener("change", () => {
    const pin = pins.find(entry => String(entry.pin) === select.value);
    if (pin?.pin === "EP" && !mould.disabled) {
      setLid(true);
      viewer.cameraOrbit = initialOrbit;
    }
    showPin(pin);
  });
  reset.addEventListener("click", () => showPin());
}

function onModelLoad() {
  const requiredLid = ["Mould compound", "Laser marking"].map(name => viewer.model.getMaterialByName(name));
  lidMaterials = [...requiredLid, viewer.model.getMaterialByName("Mould top")]
    .filter(Boolean)
    .map(material => ({material, colour: [...material.pbrMetallicRoughness.baseColorFactor]}));
  mould.disabled = requiredLid.some(material => !material);
  flip.disabled = false;
  reset.disabled = false;
  fallback.hidden = true;
  status.hidden = true;
}

viewer.addEventListener("load", onModelLoad);
if (viewer.loaded) onModelLoad();
viewer.addEventListener("error", () => {
  fallback.hidden = false;
  mould.disabled = flip.disabled = reset.disabled = true;
  status.textContent = "The 3D model could not load. Use the pin list to inspect the package.";
  status.hidden = false;
});
mould.addEventListener("click", () => setLid(!lidHidden));
flip.addEventListener("click", () => { viewer.cameraOrbit = "0deg 157deg auto"; });
reset.addEventListener("click", () => {
  viewer.cameraOrbit = initialOrbit;
  if (!mould.disabled) setLid(false);
});

loadPins().catch(error => {
  const message = document.createElement("p");
  message.textContent = error.message;
  details.replaceChildren(message);
});
