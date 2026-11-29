# ?????
rm -f $1/superbundled.luau
printf 'queue_on_teleport([===[' >> $1/superbundled.luau
cat $1/bundled.luau >> $1/superbundled.luau
printf ']===]);' >> $1/superbundled.luau
cat src/rejoin.luau >> $1/superbundled.luau

volt run --all $1/superbundled.luau
