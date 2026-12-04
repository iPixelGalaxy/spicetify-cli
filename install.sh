#!/usr/bin/env sh
# Copyright 2022 khanhas.
# Copyright 2023-present Spicetify contributors.
# Edited from project Denoland install script (https://github.com/denoland/deno_install)

set -e

for arg in "$@"; do
    shift
    case "$arg" in
        "--root") override_root=1 ;;
        *)
        if echo "$arg" | grep -qv "^-"; then
            tag="$arg"
        else
            echo "Invalid option $arg" >&2
            exit 1
        fi
    esac
done

is_root() {
    [ "$(id -u)" -eq 0 ]
}

if is_root && [ "${override_root:-0}" -eq 0 ]; then
    echo "The script was ran under sudo or as root. The script will now exit"
    echo "If you hadn't intended to do this, please execute the script without root access to avoid problems with spicetify"
    echo "To override this behavior, pass the '--root' parameter to this script"
    exit
fi

spicetify_install="$HOME/.spicetify"
exe="$spicetify_install/spicetify"
installed_exe=
if [ -x "$exe" ]; then
    installed_exe="$exe"
elif command -v spicetify >/dev/null 2>&1; then
    installed_exe=$(command -v spicetify)
fi

configure_linux_prefs() {
    if [ "$(uname -s)" != "Linux" ] || is_root; then
        return 0
    fi

    config_file=$("$1" --config)
    if [ -f "$config_file" ]; then
        configured_prefs=$("$1" config prefs_path)
        # Leave environment variable expansion to the CLI.
        case "$configured_prefs" in
            *'$'*) return 0 ;;
        esac
        if [ -f "$configured_prefs" ] && [ -r "$configured_prefs" ]; then
            return 0
        fi
    else
        # Generate the config before querying its auto-detected Spotify path.
        "$1" config spotify_path >/dev/null
    fi

    configured_spotify=$("$1" config spotify_path)
    native_prefs="${XDG_CONFIG_HOME:-$HOME/.config}/spotify/prefs"
    flatpak_prefs="$HOME/.var/app/com.spotify.Client/config/spotify/prefs"
    case "$configured_spotify" in
        */com.spotify.Client/*) preferred_prefs=$flatpak_prefs ;;
        *) preferred_prefs=$native_prefs ;;
    esac

    for prefs in "$preferred_prefs" "$native_prefs" "$HOME/.config/spotify/prefs" "$flatpak_prefs"; do
        if [ -f "$prefs" ] && [ -r "$prefs" ]; then
            "$1" config prefs_path "$prefs"
            return 0
        fi
    done

    echo "Spotify prefs file not found. If Spotify is new, open it and sign in, then rerun this installer."
}

check_linux_spotify_write_access() {
    if [ "$(uname -s)" != "Linux" ] || is_root; then
        return 0
    fi

    spotify_dir=$("$1" config spotify_path)
    case "$spotify_dir" in
        '$HOME/'*) spotify_dir="$HOME/${spotify_dir#\$HOME/}" ;;
        /*) ;;
        *) return 0 ;;
    esac
    spotify_dir=${spotify_dir%/}
    [ -d "$spotify_dir/Apps" ] || return 0

    # Applying can remove and recreate Apps as well as replace its contents.
    for dir in "$spotify_dir/Apps" "$spotify_dir"; do
        if [ ! -w "$dir" ] || [ ! -x "$dir" ]; then
            echo "Spicetify needs write access to $dir" >&2
            echo "Follow the instructions for your Spotify package, then rerun this installer as your normal user." >&2
            echo "https://spicetify.app/docs/getting-started/#linux-specific-setup" >&2
            return 1
        fi
    done
}

if [ -n "$installed_exe" ]; then
    echo "Spicetify is already installed. Do you want to fix your installation? (Y/n)"
    read -r choice < /dev/tty
    if [ "$choice" != "N" ] && [ "$choice" != "n" ]; then
        configure_linux_prefs "$installed_exe"
        check_linux_spotify_write_access "$installed_exe"
        "$installed_exe" update
        exit 0
    fi
fi

# wipe existing log
> install.log :

log() {
    echo "$1"
    echo "[$(date +'%H:%M:%S %Y-%m-%d')]" "$1" >> install.log
}

case $(uname -sm) in
    "Darwin x86_64") target="darwin-amd64" ;;
    "Darwin arm64") target="darwin-arm64" ;;
    "Linux x86_64") target="linux-amd64" ;;
    "Linux aarch64") target="linux-arm64" ;;
    *) log "Unsupported platform $(uname -sm). x86_64 and arm64 binaries for Linux and Darwin are available."; exit ;;
esac

# check for dependencies
command -v curl >/dev/null || { log "curl isn't installed!" >&2; exit 1; }
command -v tar >/dev/null || { log "tar isn't installed!" >&2; exit 1; }
command -v grep >/dev/null || { log "grep isn't installed!" >&2; exit 1; }

# download uri
releases_uri=https://github.com/spicetify/cli/releases
if [ -z "$tag" ]; then
    tag=$(curl -LsH 'Accept: application/json' $releases_uri/latest)
    tag=${tag%\,\"update_url*}
    tag=${tag##*tag_name\":\"}
    tag=${tag%\"}
fi

tag=${tag#v}

log "FETCHING Version $tag"

download_uri=$releases_uri/download/v$tag/spicetify-$tag-$target.tar.gz

# locations
tar="$spicetify_install/spicetify.tar.gz"

# installing
[ ! -d "$spicetify_install" ] && log "CREATING $spicetify_install" && mkdir -p "$spicetify_install"

log "DOWNLOADING $download_uri"
curl --fail --location --progress-bar --output "$tar" "$download_uri"

log "EXTRACTING $tar"
tar xzf "$tar" -C "$spicetify_install"

log "SETTING EXECUTABLE PERMISSIONS TO $exe"
chmod +x "$exe"

log "REMOVING $tar"
rm "$tar"

configure_linux_prefs "$exe"

notfound() {
    cat << EOINFO
Manually add the directory to your \$PATH through your shell profile
export SPICETIFY_INSTALL="$spicetify_install"
export PATH="\$PATH:$spicetify_install"
EOINFO
}

endswith_newline() {
    [ "$(od -An -c "$1" | tail -1 | grep -o '.$')" = "\n" ]
}

check() {
    path="export PATH=\$PATH:$spicetify_install"
    shellrc=$HOME/$1

    if [ "$1" = ".zshrc" ] && [ -n "${ZDOTDIR}" ]; then
        shellrc=$ZDOTDIR/$1
    fi

    # Create shellrc if it doesn't exist
    if ! [ -f "$shellrc" ]; then
        log "CREATING $shellrc"
        touch "$shellrc"
    fi

    # Still checking again, in case touch command failed
    if [ -f "$shellrc" ]; then
        if ! grep -q "$spicetify_install" "$shellrc"; then
            log "APPENDING $spicetify_install to PATH in $shellrc"
            if ! endswith_newline "$shellrc"; then
                echo >> "$shellrc"
            fi
            echo "${2:-$path}" >> "$shellrc"
            export PATH="$spicetify_install:$PATH"
        else
            log "spicetify path already set in $shellrc, continuing..."
        fi
    else
        notfound
    fi
}

case $SHELL in
    *zsh) check ".zshrc" ;;
    *bash)
        [ -f "$HOME/.bashrc" ] && check ".bashrc"
        [ -f "$HOME/.bash_profile" ] && check ".bash_profile"
    ;;
    *fish) check ".config/fish/config.fish" "fish_add_path $spicetify_install" ;;
    *) notfound ;;
esac

echo
log "spicetify v$tag was installed successfully to $spicetify_install"
if [ -n "${shellrc:-}" ] && [ -f "$shellrc" ]; then
    log "Open a new terminal or reload your shell profile to use spicetify:"
    log "  source \"$shellrc\""
    log "Then run 'spicetify --help' to get started"
else
    log "After adding spicetify to your PATH, run 'spicetify --help' to get started"
fi

echo "Do you want to install spicetify Marketplace? (Y/n)"
read -r choice < /dev/tty
if [ "$choice" = "N" ] || [ "$choice" = "n" ]; then
    echo "spicetify Marketplace installation aborted"
    exit 0
fi

log "Preparing Spotify for Marketplace installation"
check_linux_spotify_write_access "$exe"
"$exe" --no-restart auto

echo "Starting the spicetify Marketplace installation script.."
curl -fsSL "https://raw.githubusercontent.com/spicetify/spicetify-marketplace/main/resources/install.sh" | PATH="$spicetify_install:$PATH" sh
