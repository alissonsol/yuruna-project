#!/bin/bash
# LICENSEURI https://yuruna.link/license
# Copyright (c) 2019-2026 by Alisson Sol et al.
# GUID: 421c0697-f83c-428f-a3b0-1d19ee9bf6b2
# These functions prepare the local registry and build images. Each caller controls deployment.
# --- REGION: example_fail
# See https://yuruna.link/42e220c4-0019
# The runner reads the failure record from stdout. The operator reads the instructions on stderr.
example_fail() {
    local class="$1" message
    message=$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g')
    printf 'YURUNA_RESULT {"success":false,"canonical_failure_class":"%s","error_message":"%s"}\n' "$class" "$message"
    exit 1
}

# --- REGION: registry_image_matches
# The registry prefix can change when the image comes from the cache.
registry_image_matches() {
    docker image inspect -f '{{range .RepoDigests}}{{println .}}{{end}}' "$1" 2>/dev/null |
        cut -s -d '@' -f 2 | grep -Fx "$REGISTRY_DIGEST" >/dev/null
}

# --- REGION: Registry readiness and recovery
# A proxy or a redirect can give HTTP 200 when the local registry is not in operation.
registry_ready() {
    local attempt code
    for ((attempt=1; attempt<=10; attempt++)); do
        if code=$(curl -q --noproxy '*' --max-time 2 -s -o /dev/null -w '%{http_code}' http://127.0.0.1:5000/v2/) && [ "$code" = 200 ]; then
            return 0
        fi
        if [ "$attempt" -lt 10 ]; then sleep 1; fi
    done
    echo "The local registry did not return HTTP 200 for /v2/." >&2
    return 1
}

restore_registry() {
    local candidate="$1" previous="$2" saved="$3" running="$4" binding="$5"
    if [ -n "$previous" ]; then
        docker rm -f "$candidate" >/dev/null || return 1
    else
        docker rm -fv "$candidate" >/dev/null || return 1
    fi
    if [ "$saved" = true ]; then
        docker rename "$previous" registry || return 1
        # Do not start a container that can publish the registry on a different interface.
        if [ "$binding" != "127.0.0.1:5000 " ]; then
            echo "The script does not restart the previous registry. Check its ports before a manual start." >&2
            echo "Docker can start the registry automatically when the daemon starts again." >&2
        elif [ "$running" = true ]; then
            docker start "$previous" >/dev/null || return 1
        fi
    fi
}

# Keep the previous container until the new one can serve requests.
# The subshell limits the recovery trap to this operation.
activate_registry() (
    local candidate="$1" previous="$2" binding="$3" saved=false running=false image_id
    trap 'restore_registry "$candidate" "$previous" "$saved" "$running" "$binding" || echo "Cannot complete registry recovery." >&2' EXIT

    # A different process can change the image tag after the download.
    image_id=$(docker inspect -f '{{.Image}}' "$candidate") || return 1
    registry_image_matches "$image_id" || return 1
    if [ -n "$previous" ]; then
        # The operator can replace or stop the registry during the download.
        if [ "$(docker inspect -f '{{.Id}}' registry)" != "$previous" ]; then
            echo "The registry container changed. The installation stopped." >&2
            return 1
        fi
        docker rename "$previous" registry-previous || return 1
        saved=true
        running=$(docker inspect -f '{{.State.Running}}' "$previous") || return 1
        docker stop "$previous" >/dev/null || return 1
    fi
    docker rename "$candidate" registry || return 1
    docker start "$candidate" >/dev/null || return 1
    registry_ready || return 1
    trap - EXIT
    if [ "$saved" = true ]; then docker rm "$previous" >/dev/null; fi
)

# --- REGION: example_registry_prepare
example_registry_prepare() {
# --- REGION: run_bounded
# See https://yuruna.link/42e220c4-0010
run_bounded() {
    local stall="$1"
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout --foreground --kill-after=30 "$stall" "$@"
    else
        "$@"
    fi
}

# --- REGION: Locate caching proxy
# See https://yuruna.link/42f6b05f-0019
# See https://yuruna.link/42e220c4-0010
CACHE_HOST=$(printf '%s\n' "${http_proxy:-}" | sed -nE 's|^[hH][tT][tT][pP][sS]?://([^:/]+).*|\1|p')
if [ -z "$CACHE_HOST" ] && [ -r /etc/yuruna/host.env ]; then
    CACHE_HOST=$(sed -nE 's/^YURUNA_CACHING_PROXY_SERVICE_IP=([^[:space:]]+).*/\1/p' /etc/yuruna/host.env | head -n1)
fi
if [ -z "$CACHE_HOST" ] \
   && curl -fsS --max-time 10 -o /dev/null "http://yuruna-caching-proxy-service:5000/v2/" 2>/dev/null; then
    CACHE_HOST="yuruna-caching-proxy-service"
fi
if [ -n "$CACHE_HOST" ]; then
    echo "Caching proxy: ${CACHE_HOST} -- image pulls are mirrored through it."
else
    echo "Caching proxy: none in this lab -- image pulls go to the upstreams directly."
fi

# --- REGION: Bound image pulls
# See https://yuruna.link/42e220c4-0010
PULL_STALL="${YURUNA_PULL_STALL_TIMEOUT:-300}"

# Request both manifests and indexes so multi-architecture tags resolve correctly.
ACCEPT_HDR='Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json'

# --- REGION: find_local_image
# The local image can have a different registry prefix. Its repository and tag must match $1.
# If there is no match, the function returns 1.
find_local_image() {
    local want="$1" line
    while IFS= read -r line; do
        case "$line" in
            "$want"|*/"$want")
                printf '%s\n' "$line"
                return 0
                ;;
        esac
    done < <(docker image ls --format '{{.Repository}}:{{.Tag}}' 2>/dev/null)
    return 1
}

# --- REGION: warm_manifest
# See https://yuruna.link/42e220c4-0010
warm_manifest() {
    local repo="$1" digest="$2" probe code elapsed
    # In a lab without a cache, the pull uses the upstream registry directly.
    [ -n "$CACHE_HOST" ] || return 0
    echo "Request for ${CACHE_HOST}:5000/${repo}@${digest} (maximum ${PULL_STALL} s)"
    local probe_rc=0
    probe=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' \
            --max-time "$PULL_STALL" -H "$ACCEPT_HDR" \
            "http://${CACHE_HOST}:5000/v2/${repo}/manifests/${digest}") || probe_rc=$?
    code="${probe%% *}"
    elapsed="${probe##* }"
    elapsed="${elapsed%%.*}"
    case "$code" in
        200)
            echo "  -> ${repo}@${digest} in the cache (response after ${elapsed} s)"
            ;;
        ''|000)
            # See https://yuruna.link/42010605-009f
            case "$probe_rc" in
                7)  echo "  -> cache refused the connection after ${elapsed}s -- nothing is listening on ${CACHE_HOST}:5000; pulling anyway" >&2 ;;
                6)  echo "  -> cache host ${CACHE_HOST} did not resolve; pulling anyway" >&2 ;;
                28) echo "  -> cache did not answer within ${PULL_STALL}s; pulling anyway" >&2 ;;
                *)  echo "  -> cache returned no HTTP status after ${elapsed}s (curl rc=${probe_rc}); pulling anyway" >&2 ;;
            esac
            ;;
        *)
            echo "  -> cache answered HTTP ${code} after ${elapsed}s; pulling anyway" >&2
            ;;
    esac
    return 0
}

# --- REGION: Start local registry
# See https://yuruna.link/42f6b05f-0019
# See https://yuruna.link/42e220c4-0010
# The image index can change for the same release tag.
# Use the digest for downloads. Keep the tag for the local container and the proxy configuration.
REGISTRY_TAG="3.1.5"
REGISTRY_DIGEST="sha256:4462e9291b968e7103f505f94c7613450e6939a5e74809470b3984353f116e8e"
REGISTRY_IMAGE="registry:${REGISTRY_TAG}"
if [ -n "$CACHE_HOST" ]; then
    REGISTRY_PULL_REF="${CACHE_HOST}:5000/library/registry@${REGISTRY_DIGEST}"
else
    REGISTRY_PULL_REF="registry@${REGISTRY_DIGEST}"
fi
# --- REGION: Restrict registry to loopback
# See https://yuruna.link/42e220c4-0010
REGISTRY_PUBLISH="127.0.0.1:5000:5000"

local registry_id registry_volume="" registry_running registry_bind="" registry_candidate registry_previous
if registry_previous=$(docker inspect --type container -f '{{.Id}}' registry 2>/dev/null); then
    registry_bind=$(docker inspect -f '{{if and (ne .HostConfig.NetworkMode "host") (not .HostConfig.PublishAllPorts) (eq (len .HostConfig.PortBindings) 1)}}{{range (index .HostConfig.PortBindings "5000/tcp")}}{{.HostIp}}:{{.HostPort}} {{end}}{{end}}' "$registry_previous")
    registry_id=$(docker inspect -f '{{.Image}}' "$registry_previous")
    if [ "$registry_bind" = "127.0.0.1:5000 " ] && registry_image_matches "$registry_id"; then
        registry_running=$(docker inspect -f '{{.State.Running}}' "$registry_previous")
        if docker start "$registry_previous" && registry_ready; then return 0; fi
        if [ "$registry_running" = false ]; then docker stop "$registry_previous" >/dev/null; fi
        example_fail provisioning_failure "Cannot start the local registry."
    fi
    # The 2 registry versions use the same Docker volume for image data.
    registry_volume=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/lib/registry"}}{{if eq .Type "volume"}}{{.Name}}{{else if eq .Type "bind"}}{{.Source}}{{end}}{{end}}{{end}}' "$registry_previous")
    if [ -z "$registry_volume" ]; then
        example_fail provisioning_failure "Cannot replace the registry. No volume or bind mount at /var/lib/registry."
    fi
fi
# --- REGION: https://yuruna.link/42f6b05f-0019
# Wait through a cache VM restart: 10+20+40+80 allows 150 seconds for zot to return.
registry_attempts=5
registry_delay=10
for attempt in $(seq 1 "$registry_attempts"); do
    registry_local=""
    docker_out=""
    if ! registry_local=$(find_local_image "$REGISTRY_IMAGE") || ! registry_image_matches "$registry_local"; then
        registry_local=""
        # See https://yuruna.link/42010605-009e
        warm_manifest "library/registry" "$REGISTRY_DIGEST"
        if docker_out=$(run_bounded "$PULL_STALL" docker pull "$REGISTRY_PULL_REF" 2>&1); then
            registry_local="$REGISTRY_PULL_REF"
        fi
    fi
    if [ -n "$registry_local" ]; then
        if ! registry_image_matches "$registry_local"; then
            example_fail provisioning_failure "The registry image does not match the SHA-256 digest."
        fi
        # The docker create command uses the tag without a prefix.
        # This tag must identify the local image without a network request.
        [ "$registry_local" = "$REGISTRY_IMAGE" ] || docker tag "$registry_local" "$REGISTRY_IMAGE"
        # Keep the previous container until the replacement image passes the digest check.
        if registry_candidate=$(run_bounded 180 docker create -p "$REGISTRY_PUBLISH" --pull=never --restart=always \
                -v "${registry_volume:+$registry_volume:}/var/lib/registry" "$REGISTRY_IMAGE"); then
            activate_registry "$registry_candidate" "$registry_previous" "$registry_bind" ||
                example_fail provisioning_failure "Cannot start the local registry."
            break
        fi
    fi
    echo "registry start failed (attempt ${attempt}/${registry_attempts}):" >&2
    echo "$docker_out" >&2
    # --- REGION: https://yuruna.link/42e220c4-0010
    if echo "$docker_out" | grep -qiE 'connection refused|no such host|could not resolve|server misbehaving|i/o timeout|dial tcp'; then
        if [ "$attempt" -lt "$registry_attempts" ]; then
            if [ -n "$CACHE_HOST" ]; then
                echo "The proxy registry at ${CACHE_HOST}:5000 did not answer. The restart can be slow." >&2
            else
                echo "docker.io did not answer. The script will try again." >&2
            fi
        elif [ -n "$CACHE_HOST" ]; then
            echo "" >&2
            echo "ERROR: the caching proxy's registry is unreachable at ${CACHE_HOST}:5000" >&2
            echo "       and stayed unreachable across ${registry_attempts} attempts." >&2
            echo "       The guest uses only the cache for this pull." >&2
            echo "       If a guest behind a cache contacts docker.io directly, the request" >&2
            echo "       can fail because of the rate limit." >&2
            # Docker gives the same error if the guest has no IP address or the cache stops.
            # If available, the network library identifies the cause in this guest.
            if [ -r /usr/local/lib/yuruna/yuruna-network.sh ]; then
                # shellcheck disable=SC1091
                . /usr/local/lib/yuruna/yuruna-network.sh
            fi
            if command -v yuruna_net_tcp_verdict >/dev/null 2>&1; then
                echo "       This guest's view of the path: $(yuruna_net_tcp_verdict "$CACHE_HOST" 5000 2>/dev/null || true)" >&2
            fi
            echo "       Check that the caching proxy's zot is up:" >&2
            echo "           curl -fsS http://${CACHE_HOST}:5000/v2/" >&2
            echo "" >&2
            example_fail network_timeout "The guest could not connect to the registry on the caching proxy."
        else
            # This lab has no cache. The guest can only get the image from docker.io.
            echo "" >&2
            echo "ERROR: ${REGISTRY_PULL_REF} could not be pulled across" >&2
            echo "       ${registry_attempts} attempts, and this lab has no caching proxy," >&2
            echo "       so docker.io was the only source." >&2
            echo "       Check the guest's egress to docker.io:" >&2
            echo "           curl -fsS https://registry-1.docker.io/v2/" >&2
            echo "" >&2
            example_fail network_timeout "The guest could not connect to docker.io. This lab has no caching proxy."
        fi
    fi
    # --- REGION: https://yuruna.link/42e220c4-0010
    if [ -n "$CACHE_HOST" ] && echo "$docker_out" | grep -qiE 'timeout awaiting response headers|context deadline exceeded|TLS handshake timeout|Client\.Timeout exceeded'; then
        echo "" >&2
        echo "NOTE: the cache at ${CACHE_HOST}:5000 accepted the connection but did not" >&2
        echo "      return response headers in time. That is a SLOW cache, not a down" >&2
        echo "      one -- a liveness check against it will pass while pulls fail." >&2
        echo "      More time can be necessary for the download from the upstream registry." >&2
        echo "      Its own reading of that latency, and of the shared upstream pull" >&2
        echo "      budget behind it:" >&2
        echo "           curl -fsS http://${CACHE_HOST}/cache-health" >&2
        echo "" >&2
    fi
    # --- REGION: https://yuruna.link/4220a755-001d
    # At the limit for anonymous pulls, ECR Public can return HTTP 400.
    # If the script tries again immediately, the limit stays the same.
    if echo "$docker_out" | grep -qiE 'pull rate limit|toomanyrequests|429 Too Many Requests|400 Bad Request.*public\.ecr\.aws|public\.ecr\.aws.*400 Bad Request'; then
        echo "" >&2
        echo "ERROR: The upstream registry limited image pulls (toomanyrequests, HTTP 429, or HTTP 400 from ECR Public)." >&2
        echo "       Image: $REGISTRY_PULL_REF" >&2
        if [ -n "$CACHE_HOST" ]; then
            echo "       The cache holds no copy yet and its upstream is throttling the" >&2
            echo "       lab's shared egress IP." >&2
            echo "       Options: (1) wait and retry, (2) authenticate the zot proxy to upstream," >&2
            echo "                (3) bake the registry image into the guest base via cloud-init," >&2
            echo "                (4) check that the caching proxy's zot is up:" >&2
            echo "                    curl -fsS http://${CACHE_HOST}:5000/v2/" >&2
        else
            echo "       This lab has no caching proxy, so every guest pulls on its own" >&2
            echo "       and the upstream is throttling this host's egress IP directly." >&2
            echo "       Options: (1) wait and retry, (2) bring a caching proxy up so the" >&2
            echo "                lab shares one warmed copy, (3) bake the registry image" >&2
            echo "                into the guest base via cloud-init." >&2
        fi
        echo "" >&2
        example_fail network_timeout "The upstream registry limited requests for the registry image."
    fi
    if [ "$attempt" -ge "$registry_attempts" ]; then
        echo "ERROR: could not start the registry container after ${registry_attempts} attempts" >&2
        example_fail provisioning_failure "The local registry container did not start."
    fi
    echo "retrying registry start in ${registry_delay}s" >&2
    sleep "$registry_delay"
    registry_delay=$((registry_delay * 2))
done

}

# --- REGION: example_build_and_push
example_build_and_push() {
    local example_name="$1" component_name="$2"
# --- REGION: Prepare build
# See https://yuruna.link/42e220c4-0010
echo ""
echo -e "\e[1;36m==== Base images ====\e[0m"
cd "$REAL_HOME/yuruna/data/work/project/example/${example_name}/components/frontend/${component_name}" || return 1
# The deployment creates a throwaway certificate Secret without a developer PFX.
# See https://yuruna.link/42f64340-0004
export YURUNA_EXAMPLE_SELF_SIGNED_CERT=1

# --- REGION: Read Dockerfile base images
# See https://yuruna.link/42e220c4-0010
BASE_IMAGES=()
while IFS= read -r base_ref; do
    case " ${BASE_IMAGES[*]} " in *" ${base_ref} "*) ;; *) BASE_IMAGES+=("$base_ref") ;; esac
done < <(sed -nE 's/^[[:space:]]*[Ff][Rr][Oo][Mm][[:space:]]+(--[^[:space:]]+[[:space:]]+)*\$\{REGISTRY\}([^[:space:]]+).*/\2/p' Dockerfile)
BASE_IMAGES_UPSTREAM=$(sed -nE 's/^[[:space:]]*[Aa][Rr][Gg][[:space:]]+REGISTRY=([^[:space:]]+)[[:space:]]*$/\1/p' Dockerfile | tail -n 1)
BASE_IMAGES_UPSTREAM="${BASE_IMAGES_UPSTREAM%/}"
if [ "${#BASE_IMAGES[@]}" -eq 0 ] || [ -z "$BASE_IMAGES_UPSTREAM" ]; then
    echo "ERROR: $(pwd)/Dockerfile names no base image through \${REGISTRY}, or gives REGISTRY" >&2
    echo "       no default upstream, so the images to seed are unknown." >&2
    example_fail script_error "The Dockerfile must give the base images and their upstream registry."
fi

# --- REGION: Resolve registry
LOCAL_REGISTRY="localhost:5000"

# --- REGION: probe_registry
# The manifest request has a time limit of 30 seconds. On zot, the GET request also starts synchronization.
# See https://yuruna.link/42e220c4-0010
probe_registry() {
    local base="$1" ref repo ver ns=""
    if [ -n "$CACHE_HOST" ]; then
        case "$base" in
            *"${CACHE_HOST}:5000") ns="?ns=${BASE_IMAGES_UPSTREAM}" ;;
        esac
    fi
    for ref in "${BASE_IMAGES[@]}"; do
        find_local_image "$ref" >/dev/null && continue
        repo="${ref%:*}"; ver="${ref#*:}"
        if ! curl -sf -o /dev/null --max-time 30 -H "$ACCEPT_HDR" \
                "${base}/v2/${repo}/manifests/${ver}${ns}"; then
            return 1
        fi
    done
    return 0
}

# --- REGION: all_base_images_local
all_base_images_local() {
    local ref
    for ref in "${BASE_IMAGES[@]}"; do
        find_local_image "$ref" >/dev/null || return 1
    done
    return 0
}

# --- REGION: Acquire base images
# See https://yuruna.link/42010605-009d
acquire_rounds=2
acquire_delay=10
stalled_candidates=""
# An unconfigured cache is not a failed endpoint: only probe real candidates.
base_image_candidates=()
if [ -n "$CACHE_HOST" ]; then
    base_image_candidates+=("http://${CACHE_HOST}:5000|${CACHE_HOST}:5000/")
fi
base_image_candidates+=("https://${BASE_IMAGES_UPSTREAM}|${BASE_IMAGES_UPSTREAM}/")
for round in $(seq 1 "$acquire_rounds"); do
    if all_base_images_local; then
        break
    fi
    for candidate in "${base_image_candidates[@]}"; do
        base="${candidate%|*}"
        prefix="${candidate#*|}"
        # A pull can use all the available time before it stops.
        # To prevent a second wait, the script does not use this source again in this run.
        case " ${stalled_candidates} " in
            *" ${prefix} "*)
                echo "Skipping ${prefix} (stalled earlier in this run)"
                continue
                ;;
        esac
        echo "Probing registry: ${base} (round ${round}/${acquire_rounds})"
        if ! probe_registry "$base"; then
            echo "  -> not usable, trying next"
            continue
        fi
        for ref in "${BASE_IMAGES[@]}"; do
            find_local_image "$ref" >/dev/null && continue
            echo "Pulling ${prefix}${ref}"
            pull_rc=0
            run_bounded "$PULL_STALL" docker pull "${prefix}${ref}" || pull_rc=$?
            if [ "$pull_rc" -ne 0 ]; then
                if [ "$pull_rc" -eq 124 ] || [ "$pull_rc" -eq 137 ]; then
                    stalled_candidates="${stalled_candidates} ${prefix}"
                fi
                echo "  -> pull of ${prefix}${ref} failed (rc ${pull_rc}); trying next registry" >&2
                break
            fi
        done
        if all_base_images_local; then
            break
        fi
    done
    if all_base_images_local; then
        break
    fi
    if [ "$round" -lt "$acquire_rounds" ]; then
        sleep "$acquire_delay"
    fi
done

# --- REGION: Seed base images
# See https://yuruna.link/42f6b05f-001a
for ref in "${BASE_IMAGES[@]}"; do
    if ! local_ref=$(find_local_image "$ref"); then
        echo "ERROR: base image ${ref} is neither in the local docker store" >&2
        if [ -n "$CACHE_HOST" ]; then
            echo "       nor acquirable from the cache (${CACHE_HOST}:5000) or" >&2
            echo "       ${BASE_IMAGES_UPSTREAM}. Check network egress and the cache" >&2
            echo "       VM's /etc/zot/config.json." >&2
        else
            echo "       nor acquirable from ${BASE_IMAGES_UPSTREAM}, which is the only" >&2
            echo "       source in a lab with no caching proxy. Check the guest's" >&2
            echo "       network egress." >&2
        fi
        example_fail network_timeout "No source supplied the base image."
    fi
    echo "Base image ${ref} available as ${local_ref}"
    docker tag "$local_ref" "${LOCAL_REGISTRY}/${ref}"
    if ! run_bounded 300 docker push "${LOCAL_REGISTRY}/${ref}"; then
        echo "ERROR: pushing ${ref} into ${LOCAL_REGISTRY} failed -- the local" >&2
        echo "       registry container is down or wedged (docker ps; docker logs registry)." >&2
        example_fail provisioning_failure "Docker could not push a base image to the local registry."
    fi
done
REGISTRY="${LOCAL_REGISTRY}/"
echo "Using REGISTRY=${REGISTRY}"

# --- REGION: Build application
echo ""
echo -e "\e[1;36m==== Build .NET app ====\e[0m"
# Local images in FROM let the build start without a wait for remote metadata. A new attempt can restore packages in RUN.
# See https://yuruna.link/42e220c4-0010
build_attempts=3
build_delay=10
for attempt in $(seq 1 "$build_attempts"); do
    if run_bounded 600 docker build --progress=plain --rm \
            --build-arg "REGISTRY=${REGISTRY}" \
            -f Dockerfile -t "${example_name}/${component_name}:latest" .; then
        break
    fi
    if [ "$attempt" -ge "$build_attempts" ]; then
        echo "ERROR: docker build failed after ${build_attempts} attempts" >&2
        example_fail script_error "All attempts to run docker build failed."
    fi
    echo "docker build attempt ${attempt}/${build_attempts} failed; retrying in ${build_delay}s" >&2
    sleep "$build_delay"
    build_delay=$((build_delay * 2))
done

# --- REGION: Push application image
echo ""
echo -e "\e[1;36m==== Push to docker registry ====\e[0m"
docker tag "${example_name}/${component_name}:latest" "${LOCAL_REGISTRY}/${example_name}/${component_name}:latest"
if ! run_bounded 300 docker push "${LOCAL_REGISTRY}/${example_name}/${component_name}:latest"; then
    echo "ERROR: pushing ${example_name}/${component_name} into ${LOCAL_REGISTRY} failed -- the local" >&2
    echo "       registry container is down or wedged (docker ps; docker logs registry)." >&2
    example_fail provisioning_failure "Docker could not push the application image to the local registry."
fi

example_prune_build_cache

}

# --- REGION: example_prune_build_cache
# See https://yuruna.link/42a76c30-000c
# Prune only after the sole image publisher finishes, before kubelet checks its
# ephemeral-storage watermark. Cleanup is best effort and independently bounded.
example_prune_build_cache() {
    run_bounded 60 docker buildx prune --all --force >/dev/null 2>&1 || true
    run_bounded 60 docker builder prune --all --force >/dev/null 2>&1 || true
    run_bounded 60 docker image prune --force >/dev/null 2>&1 || true
}
