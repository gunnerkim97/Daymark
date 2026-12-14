# Optional checkout-local rustup installation. Existing shell tools take precedence.
if ! command -v cargo >/dev/null && [[ -x "$PWD/.build/toolchains/cargo/bin/cargo" ]]; then
    export CARGO_HOME="$PWD/.build/toolchains/cargo"
    export RUSTUP_HOME="$PWD/.build/toolchains/rustup"
    export PATH="$CARGO_HOME/bin:$PATH"
fi
