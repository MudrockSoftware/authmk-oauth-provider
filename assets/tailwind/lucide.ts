// Tailwind plugin: `lucide-<name>` classes for every icon in lucide-static,
// drawn as a CSS mask so the icon takes the text colour (currentColor).
// Size it with `size-4`, `size-5`, or `size-6` (16, 20, 24px).
import plugin from "tailwindcss/plugin"
import fs from "node:fs"
import path from "node:path"

const iconsDir = path.join(import.meta.dirname, "../node_modules/lucide-static/icons")

// Icon name -> SVG file.
const values: Record<string, string> = Object.fromEntries(
  fs
    .readdirSync(iconsDir)
    .filter(file => file.endsWith(".svg"))
    .map(file => [path.basename(file, ".svg"), path.join(iconsDir, file)])
)

export default plugin(({matchComponents, theme}) => {
  matchComponents(
    {
      lucide: (fullPath: string) => {
        const name = path.basename(fullPath, ".svg")
        const svg = fs
          .readFileSync(fullPath, "utf8")
          .replace(/<!--.*?-->/gs, "")
          // The design guide's stroke width.
          .replace('stroke-width="2"', 'stroke-width="1.5"')
          .replace(/\s+/g, " ")
          .trim()

        return {
          [`--lucide-${name}`]: `url('data:image/svg+xml;utf8,${encodeURIComponent(svg)}')`,
          "-webkit-mask": `var(--lucide-${name})`,
          mask: `var(--lucide-${name})`,
          "mask-repeat": "no-repeat",
          "mask-size": "100% 100%",
          "background-color": "currentColor",
          "vertical-align": "middle",
          display: "inline-block",
          "flex-shrink": "0",
          width: theme("spacing.6"),
          height: theme("spacing.6")
        }
      }
    },
    {values}
  )
})
