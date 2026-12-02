#!/bin/sh
# Builds the self-contained Python runtime the app embeds in its bundle
# (Engine/dist/runtime). Needs `uv` on the developer machine only; the
# finished app has no external dependency.
set -eu
cd "$(dirname "$0")"

PYTHON_VERSION=3.12
RUNTIME=dist/runtime
STAMP="$RUNTIME/.requirements"

# Up to date when the runtime was built from the current requirements.
REQUIREMENTS="requirements.txt requirements-nodeps.txt"
if [ -f "$STAMP" ] && cat $REQUIREMENTS | cmp -s - "$STAMP"; then
    exit 0
fi

UV="$(command -v uv || echo /opt/homebrew/bin/uv)"
rm -rf dist
mkdir -p dist

# A relocatable CPython (python-build-standalone), copied out of uv's store.
UV_PYTHON_INSTALL_DIR="$PWD/dist/install" "$UV" python install "$PYTHON_VERSION"
mv dist/install/cpython-"$PYTHON_VERSION"*/ "$RUNTIME"
rm -rf dist/install

PYTHON="$RUNTIME/bin/python3"
"$UV" pip install --python "$PYTHON" --break-system-packages -r requirements.txt

# mlx-vlm lets the language model look at photos. What the engine uses of it runs on the packages
# installed above; its own dependencies serve its server, audio and training tools.
"$UV" pip install --python "$PYTHON" --break-system-packages --no-deps -r requirements-nodeps.txt

# PyTorch comes along as a dependency but only reads PyTorch-format weights, which the app never
# downloads. Without it the runtime is half the size and the engine starts in a fraction of the time.
"$UV" pip uninstall --python "$PYTHON" --break-system-packages torch sympy mpmath networkx

# Bytecode is compiled once here: the runtime is read-only inside the app.
"$PYTHON" -m compileall -q --invalidation-mode unchecked-hash "$RUNTIME/lib" || true

cat $REQUIREMENTS > "$STAMP"
