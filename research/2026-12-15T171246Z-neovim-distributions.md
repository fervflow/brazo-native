# Neovim distributions for a beginner-friendly, VS Code-adjacent setup

> **Status update (2026-12-17): deferred and not part of v1.** The owner chose
> **Zed** as the primary editor, VS Code as optional, and deferred
> Neovim/LazyVim. This document is retained as the research reference for a
> later addition; its "v1" recommendations below are superseded by
> [`../decisions/gate-0.md`](../decisions/gate-0.md).

**Checked:** 2026-12-15T17:12:46Z
**Updated:** 2026-12-17T15:48:38Z
**Question:** which actively maintained Neovim distribution gives a
VS Code-oriented tablet user the easiest path to an IDE-like workflow, while
staying terminal-first, GPU-free and reproducible in the fixed Ubuntu 26.04
image?
**Verdict:** **LazyVim**, pinned with `lazy-lock.json`. **AstroNvim** is the
runner-up if the trial prefers more preconfigured IDE chrome and versioned
releases. None of these is a VS Code clone; the honest selling point is a
discoverable, keyboard-driven IDE that starts in a terminal.

## 1. What "beginner-friendly and a bit like VS Code" should mean here

It should not mean remapping VS Code shortcuts onto Neovim. Modal editing is
still Neovim; half-applied VS Code keybindings make both systems worse. For this
stack it means:

- a file explorer, fuzzy file picker, live grep and buffer switcher that are
  visible without writing Lua;
- LSP navigation and code actions, completion, formatting, diagnostics and
  debugging available through documented extras or templates;
- an integrated terminal and Git workflow that sit next to the code;
- a menu that shows available actions while learning — `which-key`, a `?`
  cheat sheet or a searchable keymap picker;
- an official starter/template, active releases and a large enough community
  that errors are searchable;
- no GPU requirement, no portal/secret-service requirement, no user namespaces;
- arm64 tools that can be baked into the image or fetched from a pinned cache.

Touch is secondary for an editor: it will run inside Kitty with the on-screen
keyboard (`wvkbd`). Tap, scroll and keyboard shortcuts work; LSP completion and
modal editing remain keyboard-first. None of the distributions below is a
touch-native GUI.

## 2. Candidates and activity (checked 2026-12-15)

| Distribution | Licence | Latest release / activity | Minimum Neovim | Model | Fit |
|---|---|---|---|---|---|
| **LazyVim** | Apache-2.0 | **v16.0.3, 2026-12-08**; active releases through the year | **0.11.2** with LuaJIT | Starter config importing LazyVim as a plugin; user overrides in `lua/plugins/`; `:LazyExtras` toggles curated language/tool bundles | **Primary recommendation**: largest maintained ecosystem, discoverable menus, rich extras, IDE-like without forking the core |
| **AstroNvim** | GPL-3.0 | **v7.1.1, 2026-12-14** | **0.12+** (current README, stable only) | Starter template imports AstroNvim; AstroCommunity packs; versioned releases | **Runner-up**: most complete preconfigured IDE surface and a stable release policy; needs a newer Neovim than Ubuntu 26.04 ships |
| **NvChad** | GPL-3.0 | Latest release tag still **v2.5, 2024-03-09**; default branch `v2.5`; repository active in late 2026 | 0.11 | Starter config imports NvChad; custom UI and base46 themes; plugins added manually | Best if minimal startup and a specific UI matter more than bundled IDE features; slower release cadence and more DIY |
| **LunarVim** | GPL-3.0 | Last release **1.4.0, 2024-05-15** | — | Separate `lvim` binary/config | Not recommended for a new install: no evidence of an active 2026 release line |
| **kickstart.nvim** | MIT (single-file starter) | Continuously maintained template, no release series | Current Neovim | One commented `init.lua` the user edits | Not a distribution: excellent for learning and total ownership, but not IDE-out-of-the-box |
| **NormalNvim** | GPL-3.0 | Release v4.5.2, 2026-02-25 | Current Neovim | Opinionated general config | Niche; no clear advantage over LazyVim/AstroNvim for a VS Code user |

Activity figures for LazyVim and AstroNvim come from their GitHub releases as
listed on 2026-12-15. The release dates matter more than star counts here.

## 3. The two real contenders

### LazyVim

LazyVim describes itself as a preconfigured Neovim setup built on `lazy.nvim`
that can be extended without forking it. The starter template is small; plugin
specs under `lua/plugins/` override defaults; `:LazyExtras` turns curated bundles
on and off from inside the editor.

For a user coming from VS Code, the useful mappings are the ones that provide
IDE affordances without leaving the keyboard:

- `which-key.nvim` pops up the available continuations after pressing the
  leader (`Space` by default). Pressing `<leader>` and waiting is the teaching
  mechanism; `<leader>sk` searches keymaps.
- The default stack includes a file explorer (Snacks explorer in current
  releases; older configs may have neo-tree), fuzzy picker/search, buffer
  switching with `<S-h>`/`<S-l>`, LSP navigation (`gd`, `gr`, `K`), code actions
  (`<leader>ca`), rename (`<leader>cr`), formatting, diagnostics and an
  integrated terminal toggle (`<C-/>`).
- Git integration includes signs and a LazyGit toggle (`<leader>gg`).
- Language and tooling packs — TypeScript/Node, Python, formatting, linting,
  DAP debugging, tests, containers and more — are enabled as extras rather than
  hand-wired per project.
- Current releases switched several pickers/explorers to folke's Snacks
  modules; older tutorials may still name Telescope/neo-tree. Keymaps are
  similar but not identical, so the in-editor keymap search is authoritative.

Relevant to this image: LazyVim currently requires **Neovim 0.11.2+ with
LuaJIT**, and the Ubuntu 26.04 archive carries **Neovim 0.11.6-1**. LazyVim
therefore works with the archive Neovim, with no separately built editor
required. Neovim 0.13.0 (released 2026-12-09) can be pinned later if a feature
needs it; it is not a prerequisite for the first setup.

Weak points: rolling releases and a large default plugin set mean the first
launch downloads a lot unless we pre-seed it; many defaults assume some Neovim
knowledge; releases are not semver majors, so the plugin lockfile is what makes
the setup reproducible. A fresh install can feel like "other people's choices"
for the first day.

### AstroNvim

AstroNvim is also a plugin/distribution imported by a starter template. Its
README advertises a fuller preconfigured surface: Neo-tree explorer, Blink
completion, Gitsigns, Heirline statusline/winbar, Bufferline, Toggleterm
terminal, Snacks Picker, Treesitter, None-ls formatting/linting, native LSP and
`nvim-dap` debugging. AstroCommunity provides a large catalogue of language and
tool packs, and AstroNvim itself makes versioned releases, which suits a pinned
image.

That makes AstroNvim the closest to a "batteries-included IDE" of the two and
the easiest to explain to someone who expects a file tree, buffer tabs and a
debugger immediately. It is actively released (v7.1.1 on 2026-12-14).

The costs for this project:

- Its current README requires **Neovim 0.12+**, while the pinned Ubuntu 26.04
  archive has 0.11.6. We would need to add an official Neovim release tarball
  (0.13.0) or AppImage to the image and keep it updated separately.
- Its configuration is another layer of imports/overrides on top of
  `lazy.nvim`; when a default misbehaves there are more projects to inspect.
- It is still modal Neovim. The IDE chrome does not make Vim motions optional.

AstroNvim is a legitimate choice if the trial's first reaction to LazyVim is
"too bare" or if reliable versioned releases matter more than using the
Ubuntu archive's Neovim.

## 4. Why not the others

- **NvChad** is a strong, lightweight UI framework, and its maintainers quote
  roughly 0.02–0.07 s startup on their test machines. But its IDE feature set is
  deliberately smaller: after the starter, the user assembles LSP, debugger,
  formatting and extra plugins. Its latest tag is still v2.5 from March 2024
  even though the repository is maintained. For a VS Code-oriented user who
  wants features discoverable on day one, LazyVim and AstroNvim are a better
  fit. NvChad becomes interesting if Gate 4 shows startup time dominating.
- **LunarVim** last shipped 1.4.0 in May 2024. It should not be chosen for a new
  2026 image.
- **kickstart.nvim** is a teaching template, not a distribution. It is the right
  answer if the goal is to learn Neovim configuration from a single file, not if
  the goal is an IDE-like setup with toggles and curated extras.
- **NormalNvim** and other smaller configs are maintained but offer no
  demonstrated advantage for this specific beginner/IDE requirement.

## 5. Proposed integration in Brazo Native

1. **Base:** official Neovim from the Ubuntu 26.04 archive (0.11.6) for the
   LazyVim path. Neovim is terminal-only, so it needs no GPU, portals or
   sandboxing; it runs directly in Kitty.
2. **Starter:** LazyVim Starter, with the generated config checked into our
   platform overlay and user changes kept in home. Do not silently overwrite a
   user's own Neovim config.
3. **Pin and pre-seed:** commit `lazy-lock.json`, pre-clone plugins and LSP
   tools (or provide a first-run "seed Neovim" step) so the first launch works
   on a slow or offline network and does not fail halfway through GitHub
   downloads. Mason-installed servers must be checked for arm64 availability;
   pyright, lua_ls, ts_ls, rust-analyzer and similar tools should be baked where
   licensing and size allow, otherwise installed on demand.
4. **Extras for the fixed workflow:** enable the Node/TypeScript and Python
   language extras plus formatter/DAP/test bundles needed by the fixed stack;
   avoid enabling every extra.
5. **System tools:** git (already in the stack), ripgrep, fd, lazygit, fzf,
   tree-sitter CLI and a C compiler for parser builds, wl-clipboard for
   Neovim's system clipboard provider, and a Nerd Font. These are ordinary
   glibc programs, not apt operations at runtime.
6. **Discoverability:** ship a short platform-owned cheat sheet that teaches
   `<leader>` + waiting for which-key, `<leader>sk`, the file picker, live grep,
   buffer switching and `<C-/>`. Do not promise VS Code keybindings.
7. **Touch path:** the editor uses Kitty's native Wayland touchscreen support
   (tap, scroll) and wvkbd text input; the LazyVim UI itself is not touch-first.

## 6. How Gate 4 should compare it with VS Code and Zed

Run the same repository and tasks through VS Code, LazyVim and (if portals and
Vulkan are ready) Zed:

- cold and warm workspace open, median of at least five runs, plus PSS/RSS;
- edit a TypeScript/Node file and a Python file: completion, go-to-definition,
  rename, diagnostics, format, run tests and debug one breakpoint;
- project-wide search, git diff/stage/commit and integrated terminal;
- first-run setup on a fresh image with no network pre-seeding, to measure how
  much of the IDE depends on live downloads;
- keyboard-only workflow and touch + on-screen-keyboard workflow;
- what each tool genuinely cannot do in the fixed environment.

VS Code stays the compatibility baseline and is not removed if LazyVim wins the
daily-driver comparison; the owner asked for both to be supported in v1. The
"default" decision at Gate 4 is about which one the image presents first and
optimises for, not about dropping the other.

## Sources checked (2026-12-15)

- LazyVim repository, README, release v16.0.3 (2026-12-08), starter and
  keymap documentation: <https://github.com/LazyVim/LazyVim> ,
  <https://github.com/LazyVim/LazyVim/releases/tag/v16.0.3> ,
  <https://www.lazyvim.org/keymaps> ,
  <https://github.com/LazyVim/starter>
- AstroNvim repository, README, latest release v7.1.1 (2026-12-14) and
  changelog: <https://github.com/AstroNvim/AstroNvim> ,
  <https://github.com/AstroNvim/AstroNvim/releases> ,
  <https://docs.astronvim.com/>
- NvChad repository and starter, latest release v2.5 (2024-03-09):
  <https://github.com/NvChad/NvChad> ,
  <https://github.com/NvChad/starter>
- LunarVim releases (latest 1.4.0, 2024-05-15):
  <https://github.com/LunarVim/LunarVim/releases>
- kickstart.nvim: <https://github.com/nvim-lua/kickstart.nvim>
- NormalNvim release v4.5.2 (2026-02-25):
  <https://github.com/NormalNvim/NormalNvim/releases>
- Neovim release v0.13.0 (2026-12-09):
  <https://github.com/neovim/neovim/releases/tag/v0.13.0>
- Ubuntu 26.04 archive Neovim version 0.11.6-1, checked through Launchpad:
  <https://launchpad.net/ubuntu/+source/neovim>
- Independent comparison context (not used as primary evidence):
  Pi Stack, "Neovim Distributions in 2026" (2026-10-19),
  <https://www.pistack.xyz/posts/2026-10-19-neovim-distributions-lazyvim-nvchad-astronvim-comparison>
