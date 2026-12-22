function mo --description 'Open micro; bare mo creates a new note in the Obsidian vault'
    # Notes vault; unnamed notes go in 📓notes/rands, never in ✅Daily.
    set -l vault /run/media/narol/HDD/obsidians/notes
    set -l notes_dir $vault/📓notes

    # Decide whether this invocation is a note:
    #   mo                  -> timestamped note
    #   mo "some title"     -> notes/some title.md
    # Paths, extensions, flags, and existing files go to micro unchanged.
    set -l note_name
    if test (count $argv) -eq 0
        set note_name (date +%Y-%m-%d-%H%M%S)
        set notes_dir $notes_dir/rands
    else if test (count $argv) -eq 1
        set -l arg (string trim -- $argv[1])
        if test -n "$arg"; and not string match -q -- '-*' $arg; and not string match -q -- '+*' $arg; and not string match -q -- '*/*' $arg; and not string match -q -- '*.*' $arg; and not test -e $arg
            set note_name $arg
        end
    end

    if set -q note_name[1]
        if not test -d $vault
            echo "mo: Obsidian vault not mounted: $vault" >&2
            return 1
        end
        mkdir -p $notes_dir; or return 1

        set -l target $notes_dir/$note_name.md
        if test (count $argv) -eq 0
            # Timestamp collision: append -1, -2, ...
            set -l n 1
            while test -e $target
                set target $notes_dir/$note_name-$n.md
                set n (math $n + 1)
            end
        end

        touch $target; or return 1
        command micro $target
    else
        command micro $argv
    end
end
