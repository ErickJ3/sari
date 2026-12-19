set -eu
if [ "$1" = --no-curl ]; then
  shift
  export CPATH="$PWD/no-curl"
fi
test "$1" = "$optimization"
case " $* " in
  *" -c "*) curl=; expected=" -pthread " ;;
  *) expected=" -lm -pthread ${curl:+-lcurl }" ;;
esac
case " $* " in
  *"$expected") ;;
  *) echo "unexpected compiler arguments: $*" >&2; exit 1 ;;
esac
for arg do
  if [ "$arg" = -lcurl ]; then
    test -n "$curl"
    curl=
  fi
done
exec cc "$@"
