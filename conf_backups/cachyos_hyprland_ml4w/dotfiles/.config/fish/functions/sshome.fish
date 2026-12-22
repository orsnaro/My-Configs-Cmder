function sshome --wraps ssh --description 'SSH to the home server over Ethernet'
    # kitty's ssh kitten copies terminfo so typed characters are not doubled.
    # It only runs inside kitty; fall back to ssh elsewhere (e.g. Alacritty).
    set -l sshcmd ssh
    if test -n "$KITTY_WINDOW_ID"
        set sshcmd kitten ssh
    end
    command $sshcmd -o IdentitiesOnly=yes -i "$HOME/.ssh/mist_staging_key" ors@192.168.1.12 $argv
end
