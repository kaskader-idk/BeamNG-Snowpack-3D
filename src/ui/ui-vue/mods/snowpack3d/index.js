// Add one independent control to Snow Weather's existing settings panel.
// The parent retains its own Vue component, presets and settings file.
import { useBridge } from "@/bridge"

const rowId = "snowpack3d-depth"
const title = "Snow depth (3D)"
let timer, current

function attach(anchor, name, api) {
  // Keep the host card's scoped style attributes without copying its controls.
  const row = anchor.cloneNode(false)
  row.id = rowId
  row.classList.add("is-slider")
  const caption = name.cloneNode(false)
  caption.textContent = title
  const value = document.createElement("em")
  for (const attr of name.getAttributeNames()) {
    if (attr.startsWith("data-v-")) value.setAttribute(attr, "")
  }
  caption.append(value)
  const slider = document.createElement("input")
  slider.type = "range"
  slider.min = "0"
  slider.max = "100"
  slider.step = "1"
  slider.disabled = true
  slider.setAttribute("bng-nav-item", "")
  slider.setAttribute("aria-label", title)
  slider.style.cssText = "width:100%;margin:0;height:1.45em;cursor:pointer;accent-color:#ff6600;appearance:auto"
  row.append(caption, slider)
  anchor.after(row)

  let editing = false
  let revision = 0
  function display() {
    value.textContent = slider.value + " cm"
    slider.setAttribute("aria-valuetext", value.textContent)
  }
  function call(method) {
    const request = ++revision
    api.engineLua("snowpackLayer and snowpackLayer." + method, cm => {
      if (request !== revision || editing || !row.isConnected) return
      slider.disabled = !Number.isFinite(cm)
      if (slider.disabled) {
        value.textContent = "–"
        return
      }
      slider.value = String(cm)
      display()
    })
  }
  slider.addEventListener("input", () => {
    editing = true
    display()
  })
  // One rebuild on release, never one rebuild per pixel during a drag.
  slider.addEventListener("change", () => {
    editing = false
    const cm = slider.valueAsNumber
    if (Number.isInteger(cm) && cm >= 0 && cm <= 100) call("setSnowDepth(" + cm + ")")
  })
  slider.addEventListener("blur", () => { editing = false })
  const refresh = () => { if (!editing) call("getSnowDepth()") }
  refresh()
  return { row, refresh }
}

export function onLoad() {
  onUnload()
  const { api } = useBridge()
  // Only watch for this menu. No mutation observer over the changing HUD.
  const panels = document.getElementsByClassName("sw-panel")
  function check() {
    if (current?.row.isConnected) {
      current.refresh()
      return
    }
    current = null
    if (!panels.length) return
    for (const name of panels[0].querySelectorAll(".sw-section .sw-card .sw-row .sw-name")) {
      if (!/^On the ground\b/i.test(name.textContent.trim())) continue
      current = attach(name.closest(".sw-row"), name, api)
      break
    }
  }
  check()
  timer = setInterval(check, 450)
}

export function onUnload() {
  clearInterval(timer)
  current?.row.remove()
  current = null
}
