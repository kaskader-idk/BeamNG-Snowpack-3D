// Add independent controls to Snow Weather's existing settings panel.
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

  const extra = []
  const fields = {}
  function control(key, label, tip, range = false) {
    const item = anchor.cloneNode(false)
    item.id = "snowpack3d-" + key
    item.title = tip
    const text = name.cloneNode(false)
    text.textContent = label
    const input = document.createElement("input")
    input.type = range ? "range" : "checkbox"
    input.setAttribute("bng-nav-item", "")
    input.setAttribute("aria-label", label)
    input.disabled = true
    if (range) {
      item.classList.add("is-slider")
      input.min = "1"
      input.max = "60"
      input.step = "1"
      input.style.cssText = slider.style.cssText
      input.addEventListener("input", () => {
        editing = true
        text.textContent = label + " · " + input.value + " cm/min"
      })
      input.addEventListener("blur", () => { editing = false })
    } else {
      input.style.cssText = "width:1.35em;height:1.35em;cursor:pointer;appearance:auto;accent-color:#ff6600"
    }
    input.addEventListener("change", () => {
      editing = false
      const val = range ? input.valueAsNumber : input.checked
      if (range && (!Number.isInteger(val) || val < 1 || val > 60)) return
      call('setOption("' + key + '",' + val + ')')
    })
    item.append(text, input)
    const previous = extra[extra.length - 1] || row
    previous.after(item)
    extra.push(item)
    fields[key] = { item, input, text, label }
  }

  let editing = false
  let revision = 0
  control("ploughed", "Pre-ploughed roads", "Compressed wheel paths and snow banks along mapped roads")
  control("ai", "AI tracks (3D)", "Nearby vehicles can push snow. Turn off to reduce CPU usage.")
  control("growth", "Snow accumulation", "Fall intensity controls growth up to 2 m. Stops when snowfall stops.")
  control("rate", "At full snowfall", "Maximum growth per minute of simulation time", true)
  function display() {
    value.textContent = slider.value + " cm"
    slider.setAttribute("aria-valuetext", value.textContent)
  }
  function call(method) {
    const request = ++revision
    api.engineLua("snowpackLayer and snowpackLayer." + method, result => {
      if (request !== revision || editing || !row.isConnected) return
      const cm = typeof result === "number" ? result : result?.depth
      slider.disabled = !Number.isFinite(cm)
      if (slider.disabled) {
        value.textContent = "–"
        for (const f of Object.values(fields)) f.input.disabled = true
        return
      }
      slider.value = String(cm)
      display()
      if (typeof result === "number") return
      for (const key of ["ploughed", "ai", "growth"]) {
        fields[key].input.disabled = false
        fields[key].input.checked = result[key] === true
      }
      const rate = fields.rate
      rate.item.style.display = result.growth ? "" : "none"
      rate.input.disabled = !result.growth
      rate.input.value = String(result.rate)
      rate.text.textContent = rate.label + " · " + result.rate + " cm/min"
      if (result.current > cm) value.textContent += " · now " + result.current + " cm"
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
  const refresh = () => { if (!editing) call("getOptions()") }
  refresh()
  return { row, refresh, remove() { for (const item of [row, ...extra]) item.remove() } }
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
    current?.remove()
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
  current?.remove()
  current = null
}
