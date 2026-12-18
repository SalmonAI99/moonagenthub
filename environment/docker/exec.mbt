///|
/// The exec channel lets a Docker agent run commands in the task container
/// without Docker access. A per-trial named volume is mounted at
/// /moonharbor/exec in both containers. The agent's client
/// (/moonharbor/tools/task-exec) writes a request directory there; a
/// dispatcher running inside the task container picks it up, runs it and
/// writes the output beside it. The host never reads the volume, so files the
/// agent places in it (symlinks included) cannot reach host paths.
pub let exec_dir = "/moonharbor/exec"

///|
pub let exec_client = "/moonharbor/tools/task-exec"

///|
/// Agent side. `task-exec [-i] [-t SECONDS] COMMAND...` joins its arguments
/// into one shell command, runs it in the task container's working directory
/// and returns its stdout, stderr and exit status. `-i` forwards stdin.
let client_script =
  #|#!/bin/sh
  #|# MoonHarbor task-exec: run a shell command in the task container.
  #|E=/moonharbor/exec
  #|usage() { echo "usage: task-exec [-i] [-t SECONDS] 'COMMAND'" >&2; exit 2; }
  #|in=; t=
  #|while [ $# -gt 0 ]; do
  #|  case $1 in
  #|    -i) in=1; shift ;;
  #|    -t) [ $# -ge 2 ] || usage; t=$2; shift 2 ;;
  #|    --) shift; break ;;
  #|    -h|--help) usage ;;
  #|    *) break ;;
  #|  esac
  #|done
  #|[ $# -gt 0 ] || usage
  #|[ -d "$E" ] || { echo "task-exec: no exec channel at $E" >&2; exit 2; }
  #|id=$(date +%s)-$$-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')
  #|d=$E/$id
  #|mkdir -m 777 "$d.tmp" || exit 2
  #|printf '%s\n' "$*" > "$d.tmp/cmd" || exit 2
  #|[ -z "$t" ] || printf '%s\n' "$t" > "$d.tmp/timeout"
  #|if [ -n "$in" ]; then cat > "$d.tmp/stdin" || exit 2; fi
  #|chmod 666 "$d.tmp"/* 2>/dev/null
  #|mv "$d.tmp" "$d.req" || exit 2
  #|while [ ! -f "$d.run/status" ]; do sleep 0.1 2>/dev/null || sleep 1; done
  #|cat "$d.run/stdout"
  #|cat "$d.run/stderr" >&2
  #|exit "$(cat "$d.run/status")"
  #|

///|
/// Task side, run detached as the task container's user in its working
/// directory. Each request runs in the background with bash when the image
/// has it, under `timeout` when the image has that (default 600 s).
let dispatcher_script =
  #|E=/moonharbor/exec
  #|S=/bin/sh; command -v bash >/dev/null 2>&1 && S=bash
  #|T=; command -v timeout >/dev/null 2>&1 && T=timeout
  #|W=$(pwd)
  #|while :; do
  #|  for r in "$E"/*.req; do
  #|    [ -d "$r" ] || continue
  #|    d=${r%.req}.run
  #|    mv "$r" "$d" 2>/dev/null || continue
  #|    (
  #|      cd "$W"
  #|      s=600; [ -f "$d/timeout" ] && s=$(cat "$d/timeout")
  #|      case $s in ''|*[!0-9]*) s=600 ;; esac
  #|      i=/dev/null; [ -f "$d/stdin" ] && i=$d/stdin
  #|      if [ -n "$T" ]; then
  #|        $T -k 5 "$s" $S "$d/cmd" <"$i" >"$d/stdout" 2>"$d/stderr"
  #|      else
  #|        $S "$d/cmd" <"$i" >"$d/stdout" 2>"$d/stderr"
  #|      fi
  #|      echo $? >"$d/status.tmp"
  #|      chmod 644 "$d/stdout" "$d/stderr" "$d/status.tmp" 2>/dev/null
  #|      mv "$d/status.tmp" "$d/status"
  #|    ) &
  #|  done
  #|  sleep 0.1 2>/dev/null || sleep 1
  #|done
  #|

///|
/// Create the exec volume and the client file (in `root`, the trial
/// directory), run `body` with the volume name, then remove the volume once
/// the containers using it are gone.
pub async fn[X] with_exec(
  name : String,
  root : String,
  body : async (String) -> X,
) -> X {
  let volume = name + "-exec"
  checked(["volume", "create", "--label", "moonharbor.trial=" + name, volume])
  |> ignore
  defer remove_volume(volume)
  @fs.write_file(root + "/.task-exec", client_script)
  @fs.chmod(root + "/.task-exec", 0o755)
  body(volume)
}

///|
/// Mounts for the task container.
pub fn exec_task_mounts(volume : String) -> Array[String] {
  ["--mount", "type=volume,source=\{volume},target=\{exec_dir}"]
}

///|
/// Mounts for the agent container: the shared volume and the client.
pub fn exec_agent_mounts(volume : String, root : String) -> Array[String] {
  [
    "--mount",
    "type=volume,source=\{volume},target=\{exec_dir}",
    "--mount",
    "type=bind,source=\{root}/.task-exec,target=\{exec_client},readonly",
  ]
}

///|
/// Open the volume to every user (agents run as the workspace owner, the task
/// as its image's user) and start the dispatcher in the running task container.
pub async fn start_dispatcher(container : String) -> Unit {
  checked(["exec", "-u", "0", container, "chmod", "777", exec_dir]) |> ignore
  checked(["exec", "-d", container, "/bin/sh", "-c", dispatcher_script])
  |> ignore
}
