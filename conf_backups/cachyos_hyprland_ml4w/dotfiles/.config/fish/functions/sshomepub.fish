function sshomepub --wraps ssh --description 'SSH to the home server through public DDNS'
    set -l sshcmd ssh
    if test -n "$KITTY_WINDOW_ID"
        set sshcmd kitten ssh
    end
    command $sshcmd -o IdentitiesOnly=yes -i "$HOME/.ssh/mist_staging_key" ors@ors.strangled.net $argv
end
