# git satchel の入力補完 (bash 用)。~/.bashrc から読み込む:
#   . ~/.git-scripts/satchel/completion.bash
# git 自身の補完 (Git for Windows の Git Bash や、Debian の bash-completion) が
# git satchel を補完するときに、この _git_satchel を呼ぶ
_git_satchel() {
  local IFS=$'\n'
  # words[0] は git、words[1] は satchel。その先から入力中の語までを渡す
  COMPREPLY=($(git satchel __complete "${words[@]:2:cword-1}" 2>/dev/null))
  # 値の後ろに空白を足す (ディレクトリ風の PC名/ のあとは足さない)
  local i
  for i in "${!COMPREPLY[@]}"; do COMPREPLY[i]="${COMPREPLY[i]} "; done
}
