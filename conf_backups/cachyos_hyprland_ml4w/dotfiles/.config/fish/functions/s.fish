function s --wraps ssh --description 'SSH via kitty helper in kitty, plain ssh elsewhere'
    if test -n "$KITTY_WINDOW_ID"
        kitten ssh $argv
    else
        command ssh $argv
    end
end
