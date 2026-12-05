#!/usr/bin/env bash
#
# model-updater.sh
# List the Ollama models installed on this machine and update them one by
# one by name or number (or all at once), or abort.
# Errors are logged to /var/log/model-updater/model-updater.log
#
# Usage:  ./model-updater.sh
#         OLLAMA_HOST=http://127.0.0.1:11434 ./model-updater.sh   (non-default server)
#

set -o pipefail

# ---------- Settings ---------------------------------------------------------
LOG_DIR="/var/log/model-updater"
LOG_FILE="${LOG_DIR}/model-updater.log"
SCRIPT_NAME="$(basename "$0")"

# ---------- Colours (only when writing to a terminal) ------------------------
if [[ -t 1 ]]; then
    BOLD=$'\e[1m'; DIM=$'\e[2m'; RED=$'\e[31m'; GREEN=$'\e[32m'
    YELLOW=$'\e[33m'; CYAN=$'\e[36m'; RESET=$'\e[0m'
else
    BOLD=""; DIM=""; RED=""; GREEN=""; YELLOW=""; CYAN=""; RESET=""
fi

# ---------- Logging ----------------------------------------------------------
setup_logging() {
    # Create the log folder under /var/log if needed. Writing there needs root,
    # so if it doesn't exist yet we ask sudo once to create it, owned by the
    # current user, so later runs don't need sudo at all.
    if [[ ! -d "$LOG_DIR" || ! -w "$LOG_DIR" ]]; then
        echo "${YELLOW}Log folder ${LOG_DIR} needs to be created or made writable (sudo).${RESET}"
        if ! sudo install -d -m 0755 -o "$(id -un)" -g "$(id -gn)" "$LOG_DIR"; then
            LOG_DIR="${HOME}/.local/state/model-updater"
            LOG_FILE="${LOG_DIR}/model-updater.log"
            mkdir -p "$LOG_DIR"
            echo "${YELLOW}Could not use /var/log; logging to ${LOG_FILE} instead.${RESET}"
        fi
    fi
    touch "$LOG_FILE" 2>/dev/null || {
        echo "${RED}Cannot write to ${LOG_FILE}. Exiting.${RESET}" >&2
        exit 1
    }
}

log_error() {
    local msg="$1"
    printf '%s [%s] ERROR: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$SCRIPT_NAME" "$msg" >> "$LOG_FILE"
    echo "${RED}Error: ${msg}${RESET}" >&2
    echo "${DIM}(logged to ${LOG_FILE})${RESET}" >&2
}

# ---------- Ollama helpers ---------------------------------------------------
check_ollama() {
    if ! command -v ollama >/dev/null 2>&1; then
        log_error "The 'ollama' command was not found in PATH."
        exit 1
    fi
    local out
    if ! out=$(ollama list 2>&1); then
        log_error "Cannot reach the Ollama server (is the ollama service running?). Details: ${out}"
        echo "Try: ${BOLD}sudo systemctl status ollama${RESET}"
        exit 1
    fi
}

# Fill the arrays MODEL_NAMES / MODEL_IDS / MODEL_SIZES / MODEL_MODIFIED
load_models() {
    MODEL_NAMES=(); MODEL_IDS=(); MODEL_SIZES=(); MODEL_MODIFIED=()
    local out line name id size modified
    if ! out=$(ollama list 2>&1); then
        log_error "Failed to list models: ${out}"
        return 1
    fi
    # Output columns: NAME  ID  SIZE  MODIFIED   (skip the header line)
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        name=$(awk '{print $1}' <<< "$line")
        id=$(awk '{print $2}' <<< "$line")
        size=$(awk '{print $3" "$4}' <<< "$line")
        modified=$(awk '{for(i=5;i<=NF;i++) printf "%s%s",$i,(i<NF?" ":""); print ""}' <<< "$line")
        MODEL_NAMES+=("$name"); MODEL_IDS+=("$id")
        MODEL_SIZES+=("$size"); MODEL_MODIFIED+=("$modified")
    done < <(tail -n +2 <<< "$out")
}

show_models() {
    echo
    echo "${BOLD}${CYAN}Installed Ollama models${RESET}"
    printf '%s\n' "------------------------------------------------------------------------------"
    printf "${BOLD}%4s  %-40s %-14s %-9s %s${RESET}\n" "#" "NAME" "ID" "SIZE" "MODIFIED"
    local i
    for i in "${!MODEL_NAMES[@]}"; do
        printf "%4d  %-40s %-14s %-9s %s\n" "$((i + 1))" "${MODEL_NAMES[$i]}" \
            "${MODEL_IDS[$i]}" "${MODEL_SIZES[$i]}" "${MODEL_MODIFIED[$i]}"
    done
    printf '%s\n' "------------------------------------------------------------------------------"
    echo "${#MODEL_NAMES[@]} model(s) installed."
}

# Short ID of a model, re-read from ollama after a pull
current_id() {
    ollama list 2>/dev/null | awk -v m="$1" 'NR>1 && $1==m {print $2}'
}

update_model() {
    local model="$1" before after tmp status
    before=$(current_id "$model")
    tmp=$(mktemp)

    echo
    echo "${BOLD}Updating ${model} ...${RESET}"
    # Show progress on screen and keep a copy so failures can be logged.
    ollama pull "$model" 2>&1 | tee "$tmp"
    status=$?

    if (( status != 0 )); then
        local details
        details=$(tr '\r' '\n' < "$tmp" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' \
                  | grep -v '^[[:space:]]*$' | tail -n 5 | paste -sd ' ' -)
        log_error "Update of '${model}' failed (exit ${status}): ${details}"
        rm -f "$tmp"
        return 1
    fi
    rm -f "$tmp"

    after=$(current_id "$model")
    if [[ -n "$before" && "$before" == "$after" ]]; then
        echo "${GREEN}${model} is already up to date (${after}).${RESET}"
    else
        echo "${GREEN}${model} updated: ${before:-none} -> ${after}.${RESET}"
    fi
}

# Turn a user answer (number or name) into a model name; empty if no match
resolve_choice() {
    local choice="$1" i
    if [[ "$choice" =~ ^[0-9]+$ ]]; then
        if (( choice >= 1 && choice <= ${#MODEL_NAMES[@]} )); then
            echo "${MODEL_NAMES[$((choice - 1))]}"
        fi
        return
    fi
    for i in "${!MODEL_NAMES[@]}"; do
        # Accept the exact name, or the name without ":latest"
        if [[ "${MODEL_NAMES[$i]}" == "$choice" || "${MODEL_NAMES[$i]}" == "${choice}:latest" ]]; then
            echo "${MODEL_NAMES[$i]}"
            return
        fi
    done
}

# ---------- Main -------------------------------------------------------------
main() {
    setup_logging
    check_ollama

    load_models || exit 1
    if (( ${#MODEL_NAMES[@]} == 0 )); then
        echo "No models are installed. Pull one with: ollama pull <model>"
        exit 0
    fi

    local answer model failed i
    while true; do
        show_models
        echo
        echo "Enter a model ${BOLD}number${RESET} or ${BOLD}name${RESET} to update it,"
        echo "  ${BOLD}a${RESET} = update all,  ${BOLD}r${RESET} = refresh list,  ${BOLD}q${RESET} = quit/abort"
        read -r -p "> " answer || { echo; exit 0; }   # Ctrl-D aborts
        answer="${answer#"${answer%%[![:space:]]*}"}"  # trim leading spaces
        answer="${answer%"${answer##*[![:space:]]}"}"  # trim trailing spaces

        case "${answer,,}" in
            q|quit|exit|abort)
                echo "Aborted. No further changes made."
                exit 0
                ;;
            "")
                continue
                ;;
            r|refresh)
                load_models
                ;;
            a|all)
                read -r -p "Update all ${#MODEL_NAMES[@]} models? [y/N] " confirm
                [[ "${confirm,,}" == y* ]] || continue
                failed=0
                for i in "${!MODEL_NAMES[@]}"; do
                    update_model "${MODEL_NAMES[$i]}" || ((failed++))
                done
                echo
                if (( failed > 0 )); then
                    echo "${YELLOW}${failed} model(s) failed to update. See ${LOG_FILE}.${RESET}"
                else
                    echo "${GREEN}All models processed.${RESET}"
                fi
                load_models
                ;;
            *)
                model=$(resolve_choice "$answer")
                if [[ -z "$model" ]]; then
                    echo "${YELLOW}'${answer}' doesn't match an installed model. Try again.${RESET}"
                    continue
                fi
                read -r -p "Update ${model}? [Y/n] " confirm
                [[ -z "$confirm" || "${confirm,,}" == y* ]] || continue
                update_model "$model"
                load_models
                ;;
        esac
    done
}

trap 'echo; echo "Interrupted. Aborting."; exit 130' INT
main "$@"
