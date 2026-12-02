if [[ $# -eq 2 && "$2" == "direct" ]]; then
	# ?????
	rm -f $1/superbundled.luau
	printf 'queue_on_teleport([===[' >> $1/superbundled.luau
	cat $1/bundled.luau >> $1/superbundled.luau
	printf ']===]);' >> $1/superbundled.luau
	cat src/rejoin.luau >> $1/superbundled.luau

	volt run --all $1/superbundled.luau
else
	rm -f $1/bootstrap.luau
	cat bootstrap.luau >> $1/bootstrap.luau
	volt run --all $1/bootstrap.luau
fi
