#!/usr/bin/env bash
# Run this module's examples and tests from your machine, with your own Azure CLI login (az login).
#
#   ./scripts/tf.sh init       # download the providers for the example
#   ./scripts/tf.sh validate   # check the formatting, the module and every example
#   ./scripts/tf.sh plan       # plan the example and save the plan
#   ./scripts/tf.sh apply      # show the saved plan and apply it after a prompt (or plan first if there is none)
#   ./scripts/tf.sh destroy    # destroy the whole example, app and its host storage included (asks for confirmation)
#   ./scripts/tf.sh destroy-non-protected
#                              # destroy the example except the app, its host storage, their roles and
#                              # the resource groups (asks for confirmation)
#   ./scripts/tf.sh test       # run the plan tests (no Azure needed)
#   ./scripts/tf.sh docs       # regenerate the inputs and outputs in README.md (needs Docker)
#   ./scripts/tf.sh <other>    # any other terraform command on the example, e.g. "output"
#
# A module isn't deployed on its own, so init, plan, apply and destroy work on one of the examples.
# EXAMPLE chooses which: default (the default) or complete. Its state is a local file in the example's
# folder, so don't delete that folder while the example is deployed.
#
# plan, apply and the destroy commands warn if your copy is missing commits from main on GitHub, because
# the example would then use an old version of the module.
#
# destroy-non-protected keeps PROTECTED_RESOURCES. It stops without destroying anything if the plan
# would delete one of them, for example because it depends on a resource being destroyed.
#
# Settings can be overridden with environment variables of the same name.
set -euo pipefail

EXAMPLE="${EXAMPLE:-default}"
TERRAFORM_DOCS_VERSION="${TERRAFORM_DOCS_VERSION:-0.20.0}" # Same version as .github/workflows/pr.yml
PLAN_FILE="tfplan"
DESTROY_PLAN_FILE="tfplan-destroy"
# Space-separated resource addresses (or patterns) that destroy-non-protected keeps. The app's names
# and resource group depend on random_string.suffix, so that has to stay too
PROTECTED_RESOURCES="${PROTECTED_RESOURCES:-module.functionapp.azurerm_linux_function_app.this module.functionapp.azurerm_storage_account.this module.functionapp.azurerm_role_assignment.host module.functionapp.azurerm_role_assignment.this azurerm_resource_group.example azurerm_resource_group.plan azurerm_user_assigned_identity.example azurerm_service_plan.example random_string.suffix}"

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="$REPO_DIR/examples/$EXAMPLE"
if [ ! -d "$TF_DIR" ]; then
  echo "There is no example called '$EXAMPLE'. Choose one of these:" >&2
  for example in "$REPO_DIR"/examples/*/; do echo "  $(basename "$example")" >&2; done
  exit 1
fi
tf() { terraform -chdir="$TF_DIR" "$@"; }

# True if the state address is a protected resource, an instance of one (count/for_each), or inside a
# protected module
is_protected() {
  local protected protected_list
  read -ra protected_list <<<"$PROTECTED_RESOURCES" # read doesn't expand the patterns as file names
  for protected in "${protected_list[@]}"; do
    # shellcheck disable=SC2254 # $protected is meant to be matched as a pattern
    case "$1" in
      $protected | $protected\[* | $protected.*) return 0 ;;
    esac
  done
  return 1
}

# Warn if origin/main has commits this copy doesn't. Never stops the command: it may be deliberate,
# and GitHub may be unreachable.
warn_if_behind() {
  local behind
  # Fail instead of prompting for a sign-in, and give up on a connection that stalls
  if ! GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=10" \
    git -C "$TF_DIR" -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 fetch --quiet origin main 2>/dev/null; then
    echo "WARNING: couldn't check GitHub, so your copy may be out of date." >&2
    return 0
  fi
  behind="$(git -C "$TF_DIR" rev-list --count HEAD..FETCH_HEAD)"
  if [ "$behind" -gt 0 ]; then
    echo "WARNING: your copy is missing $behind commit(s) from main on GitHub. The example will use" >&2
    echo "         an old version of the module. Update it (git pull, or merge main into your branch) and plan again." >&2
  fi
}

need_azure() {
  if ! az account show --output none 2>/dev/null; then
    echo "Not logged in to Azure. Run 'az login' first." >&2
    exit 1
  fi
  export ARM_SUBSCRIPTION_ID="${ARM_SUBSCRIPTION_ID:-$(az account show --query id --output tsv)}"
}

need_init() {
  if [ ! -d "$TF_DIR/.terraform" ]; then tf init -input=false >&2; fi
}

command="${1:-}"
[ $# -gt 0 ] && shift

case "$command" in
  plan | apply | destroy | destroy-non-protected) warn_if_behind ;;
esac

case "$command" in
  init)
    tf init -input=false "$@"
    ;;
  validate)
    terraform -chdir="$REPO_DIR" fmt -check -recursive
    terraform -chdir="$REPO_DIR" init -input=false -backend=false >/dev/null
    terraform -chdir="$REPO_DIR" validate
    for example in "$REPO_DIR"/examples/*/; do
      echo "== $(basename "$example")"
      terraform -chdir="$example" init -input=false >/dev/null
      terraform -chdir="$example" validate
    done
    ;;
  plan)
    need_azure
    need_init
    tf plan -input=false -out="$PLAN_FILE" "$@"
    ;;
  apply)
    need_azure
    need_init
    if [ $# -eq 0 ] && [ -f "$TF_DIR/$PLAN_FILE" ]; then
      # Terraform applies a saved plan without asking, so show it and ask here
      tf show "$PLAN_FILE"
      echo "This plan was saved at $(date -r "$TF_DIR/$PLAN_FILE" '+%Y-%m-%d %H:%M')." >&2
      answer=""
      read -r -p "Apply it to the $EXAMPLE example? Only 'yes' will be accepted: " answer || true
      if [ "$answer" != "yes" ]; then
        echo "Cancelled, nothing was changed. The plan is still saved: run plan again to replace it." >&2
        exit 1
      fi
      tf apply -input=false "$PLAN_FILE"
      rm -f "$TF_DIR/$PLAN_FILE"
    else
      tf apply "$@"
    fi
    ;;
  destroy)
    need_azure
    need_init
    tf destroy "$@"
    ;;
  destroy-non-protected)
    need_azure
    need_init
    state_list="$(tf state list)"

    # Target every managed resource that isn't protected (data sources aren't destroyed)
    targets=()
    kept=()
    while IFS= read -r address; do
      [ -n "$address" ] || continue
      case "$address" in data.* | *.data.*) continue ;; esac
      if is_protected "$address"; then
        kept+=("$address")
      else
        targets+=("-target=$address")
      fi
    done <<<"$state_list"

    echo "Protected (kept, and left in the state):" >&2
    if [ ${#kept[@]} -gt 0 ]; then printf '  %s\n' "${kept[@]}" >&2; else echo "  (none)" >&2; fi

    if [ ${#targets[@]} -eq 0 ]; then
      echo "Nothing to destroy: the state has no unprotected resources." >&2
      exit 0
    fi

    tf plan -destroy -input=false -out="$DESTROY_PLAN_FILE" "${targets[@]}" "$@"

    # A targeted destroy also destroys anything that depends on a target, so check the plan really
    # leaves the protected resources alone before applying it
    deleting="$(tf show -json "$DESTROY_PLAN_FILE" | jq -r '.resource_changes[]? | select(.change.actions | index("delete")) | .address')"
    blocked=()
    while IFS= read -r address; do
      [ -n "$address" ] || continue
      if is_protected "$address"; then blocked+=("$address"); fi
    done <<<"$deleting"
    if [ ${#blocked[@]} -gt 0 ]; then
      rm -f "$TF_DIR/$DESTROY_PLAN_FILE"
      echo "Stopped: the plan would destroy protected resources, probably because they depend on resources being destroyed:" >&2
      printf '  %s\n' "${blocked[@]}" >&2
      exit 1
    fi

    read -r -p "Destroy the resources above, keeping the protected ones? Only 'yes' will be accepted: " answer
    if [ "$answer" != "yes" ]; then
      rm -f "$TF_DIR/$DESTROY_PLAN_FILE"
      echo "Cancelled, nothing was destroyed." >&2
      exit 1
    fi

    tf apply -input=false "$DESTROY_PLAN_FILE"
    rm -f "$TF_DIR/$DESTROY_PLAN_FILE"

    echo "Resources left in the state:" >&2
    tf state list >&2
    ;;
  test)
    terraform -chdir="$REPO_DIR" init -input=false -backend=false >/dev/null
    terraform -chdir="$REPO_DIR" test "$@"
    ;;
  docs)
    docker run --rm --user "$(id -u)" --volume "$REPO_DIR:/module" "quay.io/terraform-docs/terraform-docs:$TERRAFORM_DOCS_VERSION" /module
    ;;
  "")
    # Print the usage comment at the top of this file
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"
    exit 1
    ;;
  *)
    need_azure
    need_init
    tf "$command" "$@"
    ;;
esac
