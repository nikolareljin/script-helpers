# safe_rm

`rm -rf` that refuses a target no script means to remove. An unset variable
turns `"$dir/$name"` into `/$name` and `"$dir"` into an empty path; `safe_rm_rf`
stops before `rm` runs. Needs no other module; runs on bash 3.2 and under
`set -euo pipefail`.

```bash
source "$SCRIPT_HELPERS_DIR/helpers.sh"
shlib_import safe_rm

tmp="$(mktemp -d)" || exit 1
safe_rm_rf "$tmp"                                  # the same as rm -rf -- "$tmp"
safe_rm_rf --under "$out_dir" "$out_dir/$name"     # refused when $name is empty
```

- Every path is checked before anything is removed: one refused path removes
  nothing.
- A path that does not exist is not an error, as with `rm -rf`.
- `--under` compares text. Pass the parent and the paths as absolute paths
  resolved the same way (both through `pwd -P`, or neither).

Functions
---------

- safe_rm_rf [--under parent] path...
  - Purpose: Remove files and directories with `rm -rf --`, after checking each path.
  - Behavior: Refuses an empty path and `/` (also `//`). With `--under parent`, also refuses a path that is not below `parent` (`parent` itself included), a path with a `.` or `..` last component or a `..` component, and an empty or `/` parent. A trailing slash on the parent or a path is ignored.
  - Returns: 0 removed or already absent; 2 a refused path or no path given, with nothing removed; otherwise the exit code of `rm`.
  - Output: stderr one `[ERROR] safe_rm_rf: ...` line for a refusal (control characters in the path shown as `?`), and what `rm` prints.
  - Example: `safe_rm_rf --under "$abs_out" "$abs_out/$slug"`
