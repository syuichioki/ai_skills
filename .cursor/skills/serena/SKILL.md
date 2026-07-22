---
name: serena
description: Use Serena MCP for semantic code navigation, safe renames, and symbol-level edits. Initialize with serena project index when .serena is missing; activate the project at work start. Do not use for library docs (Context7) or huge log analysis (Context Mode).
---

# Serena

Actively use Serena for semantic navigation, symbol-level edits, safe rename/reference updates, and local structure checks.

## Project lifecycle

1. If the repo has no `.serena` (or no `.serena/project.yml`), run `serena project index` from the project root before relying on Serena (`serena project create --index` is also fine).
2. At the start of work, activate the Serena project (`activate_project` or an explicit activate instruction) unless MCP was already started with `--project` / `--project-from-cwd` for that root.

## Use when

- Semantic navigation or symbol-level edits are required
- Safe rename / reference updates across a bounded set of files
- Brief and current structure disagree, or CodeGraph is unavailable

## Do not use when

- You only need current external library documentation (use Context7)
- You are processing large tool outputs or logs (use Context Mode)
- Call/impact graphs are available in CodeGraph (prefer CodeGraph for that, Serena alongside as needed)
