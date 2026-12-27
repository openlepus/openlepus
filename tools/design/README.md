# OpenLepus design foundations

This offline study exercises the [interface guidelines](../../docs/interface.md) without changing device pages, image contents or the main MoonBit workspace. All readings are examples. The guide makes no requests to a device.

## Build the preview

Use the project MoonBit SDK, Node and a local [Spiro checkout](https://github.com/openlepus/spiro/tree/b29dc50aa6e49b3f15b761f4ab43e3711859ae38). Set `SPIRO` to its absolute path. The browser check uses Chrome and playwright-core from the checkout's locked npm development dependencies. Run these commands from this directory.

```sh
MOON_WORK=off moon run build.mbtx "$SPIRO"
NODE_PATH="$SPIRO/node_modules" MOON_WORK=off moon run verify.mbtx
```

Open `_build/guide/index.html` directly. The single file embeds the CSS, brand artwork and interactions. Only the build requires the Spiro compiler. The build stages the two small modules in an isolated workspace, runs Spiro build and check, then renders the HTML using the generated bindings.

## How the pieces fit

- [Tokens](author/tokens/tokens.mbt) name common sizes and semantic colors. One definition supplies both day and night values. Preserve distinct meanings such as upload and healthy status even when hues are close.
- [Primitives](author/primitives/styles.mbt) export individual rules and reusable arrays of rules. Use a rule for one instruction such as `tight`. Spread a style such as `..@p.row` into another style. Only the showcase exports class bindings.
- [Showcase styles](author/showcase/styles.mbt) compose the primitives and declare stylesheet order. [The renderer](site/main.mbt) uses class bindings. The [interactive examples](guide.js) read rendered sizes, theme colors and font metrics from the browser.
- [The browser check](verify.mbtx) covers both languages and themes, viewport overflow, menu navigation, palette expansion, a simulated clipboard, keyboard focus, layout changes and status feedback. The local screenshots stay in the build directory.

Review the palette, scale, type hierarchy and interaction examples before adopting them in device components. A visible state includes text and a symbol as well as color.
