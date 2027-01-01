# git satchel の入力補完 (bash 用)。~/.bashrc から読み込む:
#   . ~/.git-scripts/satchel/completion.bash
# git 自身の補完 (Git for Windows の Git Bash や、Debian の bash-completion) が
# git satchel を補完するときに、この _git_satchel を呼ぶ
_git_satchel() {
  # words と cword は git の補完が用意する。satchel の次の語から入力中の語までを渡す
  local i start=-1 args=()
  for ((i = 1; i < cword; i++)); do
    if [ "${words[i]}" = satchel ]; then start=$((i + 1)); break; fi
  done
  [ "$start" -gt 0 ] || return 0
  for ((i = start; i <= cword; i++)); do args[${#args[@]}]=${words[i]-}; done
  local IFS=$'\n'
  COMPREPLY=($(git satchel __complete "${args[@]}" 2>/dev/null))
  # 値の後ろに空白を足す (<バックアップ先>/<PC名>/ のように / で終わる途中の候補には足さない)
  for ((i = 0; i < ${#COMPREPLY[@]}; i++)); do
    case "${COMPREPLY[i]}" in */) ;; *) COMPREPLY[i]="${COMPREPLY[i]} " ;; esac
  done
}
