# Prepare Android Device Manager: the proxy's shared token (created once), the
# nginx snippet that adds it to proxied requests, and the static web UI
# copied out of upstream's data-only image whenever ADM_VERSION changes.
#
# Environment: ADM_VERSION, ADM_WEB_IMAGE, ADM_WEB_ROOT, ADM_TOKEN_ENV_FILE,
# ADM_NGINX_SNIPPET_DIR, ADM_NGINX_GROUP.

setup_token() {
  if [[ ! -s "$ADM_TOKEN_ENV_FILE" ]]
  then
    (
      umask 077
      printf 'AUTH_TOKEN=%s\n' "$(openssl rand -hex 32)" \
        > "${ADM_TOKEN_ENV_FILE}.new"
    )
    mv "${ADM_TOKEN_ENV_FILE}.new" "$ADM_TOKEN_ENV_FILE"
  fi

  local token
  token="$(cut -d= -f2- "$ADM_TOKEN_ENV_FILE")"

  install -d -m 0750 -o root -g "$ADM_NGINX_GROUP" "$ADM_NGINX_SNIPPET_DIR"
  local snippet="${ADM_NGINX_SNIPPET_DIR}/auth.conf"
  (
    umask 027
    printf 'proxy_set_header Authorization "Bearer %s";\n' "$token" \
      > "${snippet}.new"
  )
  chgrp "$ADM_NGINX_GROUP" "${snippet}.new"
  mv "${snippet}.new" "$snippet"
}

CONTAINER_ID=""

cleanup() {
  if [[ -n "$CONTAINER_ID" ]]
  then
    docker rm "$CONTAINER_ID" >/dev/null || true
  fi
  rm -rf "${ADM_WEB_ROOT}.new" "${ADM_WEB_ROOT}.old"
}

setup_web() {
  local current
  current="$(cat "${ADM_WEB_ROOT}/.adm-version" 2>/dev/null || true)"
  if [[ "$current" == "$ADM_VERSION" ]]
  then
    return 0
  fi

  echo "Installing web UI ${ADM_VERSION} (was: ${current:-none})"
  trap cleanup EXIT
  docker pull "$ADM_WEB_IMAGE"
  # The image has no command; one is needed to create (not run) a container
  CONTAINER_ID="$(docker create "$ADM_WEB_IMAGE" /none)"

  rm -rf "${ADM_WEB_ROOT}.new"
  mkdir -p "${ADM_WEB_ROOT}.new"
  docker cp "${CONTAINER_ID}:/." "${ADM_WEB_ROOT}.new"
  # Docker's own scaffolding of every container, not part of the image
  rm -rf "${ADM_WEB_ROOT}.new/"{.dockerenv,dev,etc,proc,sys}
  echo "$ADM_VERSION" > "${ADM_WEB_ROOT}.new/.adm-version"
  chmod -R a+rX "${ADM_WEB_ROOT}.new"

  rm -rf "${ADM_WEB_ROOT}.old"
  if [[ -e "$ADM_WEB_ROOT" ]]
  then
    mv "$ADM_WEB_ROOT" "${ADM_WEB_ROOT}.old"
  fi
  mv "${ADM_WEB_ROOT}.new" "$ADM_WEB_ROOT"
}

main() {
  setup_token
  setup_web
}

main "$@"
