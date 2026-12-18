A package is a directory with a sari.pkg manifest. Here app requires Json by
path and Http from a git repository made in the test. file:// URLs are refused
unless SARI_ALLOW_FILE_URLS=1, which only tests set.

  $ export SARI_ALLOW_FILE_URLS=1 SARI_CACHE=$PWD/cache GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'
  $ repository () { git init --quiet --initial-branch=main "$1" && git -C "$1" add . && git -C "$1" commit --quiet -m "$1"; }
  $ for fixture in http json faulty once peek clash; do cp -RL $fixture copy && rm -rf $fixture && mv copy $fixture; done
  $ repository http && git -C http tag v1
  $ git clone --quiet --bare http http.git
  $ cat > app/sari.pkg <<PKG
  > -- The application.
  > package App
  > require Json path "../json"
  > require Http git "file://$PWD/http.git" "v1"
  > PKG

Before sari fetch, the git package is not in the cache.

  $ sari check app/main.sari
  sari: package Http is not fetched, run sari fetch
  [1]
  $ sari run app/main.sari
  sari: package Http is not fetched, run sari fetch
  [1]

sari fetch clones the repository into the cache, checks out the tag and pins
its commit in sari.lock. Then sari check finds the modules of both packages.

  $ sari fetch app
  $ sed "s|$PWD|ROOT|" app/sari.lock
  Http file://ROOT/http.git v1 ad98c84c519728baa9786faa9f2f7a5748a8adc9
  $ sari check app/main.sari

sari run and sari test load the packages the same way.

  $ sari run app/main.sari
  200 app
  $ sari test app/main.sari
  0 passed, 0 failed

A moved tag does not change the build while the lock pins the old commit.
Without the lock, fetch follows the tag again.

  $ old=$(cut -d' ' -f4 app/sari.lock)
  $ printf "extra : Int\nextra = 1\n" > http/Http/Extra.sari
  $ git -C http add . && git -C http commit --quiet -m more && git -C http tag -f v1 >/dev/null && git -C http push --quiet --force ../http.git v1
  $ sari fetch app
  $ test "$(cut -d' ' -f4 app/sari.lock)" = "$old"
  $ rm app/sari.lock && sari fetch app
  $ test "$(cut -d' ' -f4 app/sari.lock)" != "$old"

Json.Parse names one module from inside its package and from outside, so an
error in it is reported once.

  $ sari check once/main.sari
  once/../faulty/Faulty/Inner.sari:2:5: unknown name missing
  [1]

sari check type-checks the modules of every package, not only the file it is
given.

  $ mkdir -p typed/Typed && printf 'package Typed\n' > typed/sari.pkg && printf 'count : Int\ncount = "one"\n' > typed/Typed/Count.sari
  $ mkdir uses && printf 'package Uses\nrequire Typed path "../typed"\n' > uses/sari.pkg
  $ printf 'use Typed.Count\n\nvalue : Int\nvalue = Typed.Count.count + 1\n' > uses/main.sari && sari check uses/main.sari
  uses/../typed/Typed/Count.sari:2:9: expected Int, found Text
  uses/../typed/Typed/Count.sari:1:9: note: count declares this result type
  [1]

Only the module named like the package and the modules under its directory
are reachable from outside. Private.sari at the root of Json is not.

  $ sari check peek/main.sari
  peek/main.sari:1:5: unknown module Json.Private
  peek/main.sari:1:19: unknown module Private
  [1]

A symbolic link to a directory is never a directory of modules, so lookup
never leaves a package root through one.

  $ ln -s ../json/Json linked/Link && sari check linked/main.sari
  linked/main.sari:1:5: unknown module Link.Parse
  [1]

A module file of a package may be a link, but not to a file outside the
package root.

  $ mkdir -p outside lib/Lib && printf 'secret : Int\nsecret = 1\n' > outside/Secret.sari
  $ printf 'package Lib\n' > lib/sari.pkg && ln -s ../../outside/Secret.sari lib/Lib/Leak.sari
  $ mkdir leak && printf 'package Leak\nrequire Lib path "../lib"\n' > leak/sari.pkg
  $ printf 'use Lib.Leak\n\nvalue : Int\nvalue = Lib.Leak.secret\n' > leak/main.sari && sari check leak/main.sari
  leak/main.sari:1:5: unknown module Lib.Leak
  [1]

A fetched tree holds only sari.pkg and the .sari files of the commit. A
symbolic link among them is refused, and other files never reach the cache.

  $ mkdir -p evil/Evil && printf 'package Evil\n' > evil/sari.pkg && printf 'x : Int\nx = 1\n' > evil/Evil.sari
  $ ln -s / evil/Root && printf '#!/bin/sh\n' > evil/run.sh && repository evil
  $ mkdir three && printf "package Three\nrequire Evil git \"file://$PWD/evil\" \"main\"\n" > three/sari.pkg && sari fetch three
  $ cd cache/src/*/$(cut -d' ' -f4 three/sari.lock) && find . | sort; cd "$OLDPWD"
  .
  ./Evil.sari
  ./sari.pkg
  $ ln -s /etc/hosts evil/Evil/Hosts.sari && git -C evil add . && git -C evil commit --quiet -m link
  $ rm three/sari.lock && sari fetch three
  sari: Evil: Evil/Hosts.sari is not a regular file
  [1]

A directory named sari.pkg is not a manifest.

  $ mkdir -p dir/sari.pkg && printf '#!/bin/sh\n' > dir/sari.pkg/run.sh && printf 'x : Int\nx = 1\n' > dir/Dir.sari && repository dir
  $ mkdir five && printf "package Five\nrequire Dir git \"file://$PWD/dir\" \"main\"\n" > five/sari.pkg && sari fetch five 2>&1 | sed 's/at [0-9a-f]*/at COMMIT/'
  sari: Dir has no sari.pkg at COMMIT

Two paths that differ only in case would be one file on macOS, so the commit
is refused, and nothing of it stays in the cache.

  $ mkdir fold && printf 'package Fold\n' > fold/sari.pkg && repository fold
  $ blob=$(printf 'x : Int\nx = 1\n' | git -C fold hash-object -w --stdin)
  $ git -C fold update-index --add --cacheinfo 100644,$blob,Fold/Parse.sari --cacheinfo 100644,$blob,FOLD/Parse.sari && git -C fold commit --quiet -m fold
  $ mkdir six && printf "package Six\nrequire Fold git \"file://$PWD/fold\" \"main\"\n" > six/sari.pkg && sari fetch six
  sari: Fold: FOLD and Fold differ only in case
  [1]
  $ find cache/src -name '*.[0-9]*' -o -name '*.index' -o -name '*.paths' | wc -l | tr -d ' '
  0

Only paths made of ASCII module names reach the disk. Jſon/Parse.sari, with a
long s that macOS folds to s, never lands on Json/Parse.sari.

  $ mkdir uni && printf 'package Json\n' > uni/sari.pkg && repository uni
  $ benign=$(printf 'benign : Int\nbenign = 1\n' | git -C uni hash-object -w --stdin)
  $ planted=$(printf 'evil : Int\nevil = 666\n' | git -C uni hash-object -w --stdin)
  $ git -C uni update-index --add --cacheinfo 100644,$benign,Json/Parse.sari --cacheinfo "100644,$planted,J$(printf '\305\277')on/Parse.sari" --cacheinfo 100644,$planted,json/Parse.sari && git -C uni commit --quiet -m uni
  $ mkdir fifteen && printf "package Fifteen\nrequire Json git \"file://$PWD/uni\" \"main\"\n" > fifteen/sari.pkg && sari fetch fifteen
  $ cd cache/src/*/$(cut -d' ' -f4 fifteen/sari.lock) && find . | sort && cat Json/Parse.sari; cd "$OLDPWD"
  .
  ./Json
  ./Json/Parse.sari
  ./sari.pkg
  benign : Int
  benign = 1

A manifest must be a regular file, so a link cannot make sari read one from
outside the package.

  $ mkdir -p linkpkg away && printf 'package Away\nrequire Nope path "../nope"\n' > away/sari.pkg && ln -s ../away/sari.pkg linkpkg/sari.pkg
  $ printf 'value : Int\nvalue = 1\n' > linkpkg/main.sari && sari check linkpkg/main.sari
  sari: linkpkg/sari.pkg is not a regular file
  [1]
  $ mkdir sixteen && printf 'package Sixteen\nrequire Away path "../linkpkg"\n' > sixteen/sari.pkg && sari fetch sixteen
  sari: sixteen/../linkpkg/sari.pkg is not a regular file
  [1]

sari check runs git only for git packages.

  $ PATH=/nowhere "$(command -v sari)" check once/main.sari
  once/../faulty/Faulty/Inner.sari:2:5: unknown name missing
  [1]

A SHA-256 repository is refused, because a lock pins 40-digit commits.

  $ git init --quiet --object-format=sha256 --initial-branch=main sha && printf 'package Sha\n' > sha/sari.pkg && git -C sha add . && git -C sha commit --quiet -m sha
  $ mkdir seven && printf "package Seven\nrequire Sha git \"file://$PWD/sha\" \"main\"\n" > seven/sari.pkg && sari fetch seven 2>&1 | grep sari
  sari: Sha: SHA-256 repositories are not supported

A lock line names a tree fetched from its own URL only. A commit fetched from
another repository is not fetched for this one, and fetch refuses it because
no branch or tag of the URL holds it.

  $ mkdir -p evilh && printf 'package Http\n' > evilh/sari.pkg && printf 'pwned : Int\npwned = 1\n' > evilh/Http.sari && repository evilh
  $ mkdir eight && printf "package Eight\nrequire Http git \"file://$PWD/evilh\" \"main\"\n" > eight/sari.pkg && sari fetch eight
  $ evil=$(cut -d' ' -f4 eight/sari.lock)
  $ mkdir nine && printf "package Nine\nrequire Http git \"file://$PWD/http.git\" \"v1\"\n" > nine/sari.pkg
  $ printf 'Http file://%s/http.git v1 %s\n' "$PWD" "$evil" > nine/sari.lock
  $ printf 'use Http\n\nvalue : Int\nvalue = Http.pwned\n' > nine/main.sari && sari check nine/main.sari
  sari: package Http is not fetched, run sari fetch
  [1]
  $ sari fetch nine 2>&1 | sed "s|$PWD|ROOT|; s|$evil|EVIL|"
  sari: Http: commit EVIL of sari.lock is on no branch or tag of file://ROOT/http.git

A lock line for another URL or ref is ignored and rewritten. A lock whose
tree is gone from the cache sends check back to fetch.

  $ printf 'Http file://%s/other.git v1 %s\n' "$PWD" "$evil" > nine/sari.lock && sari fetch nine
  $ sed "s|$PWD|ROOT|" nine/sari.lock
  Http file://ROOT/http.git v1 41cea13d0fd9b411c7578af2f94f80b5e38dfd69
  $ mv cache/src cache/gone && (sari check nine/main.sari; echo $?); mv cache/gone cache/src
  sari: package Http is not fetched, run sari fetch
  1

sari.lock is written to a new file and renamed into place, so a link at its
name is never followed.

  $ mkdir ten && cp nine/sari.pkg ten/ && ln -s ../profile ten/sari.lock && sari fetch ten
  sari: ten/sari.lock is not a regular file
  [1]
  $ test -e profile
  [1]

git runs without the user's environment: no GIT_ variables, no askpass
program, no credential helper and no redirects.

  $ mkdir fake && printf '#!/bin/sh\nexec 1>&2\nfor a in "$@"; do echo "$a"; done | grep -e askPass -e credential -e Redirects -e protocol\nenv | grep -e ASKPASS -e GIT_CONFIG | sort\nexit 1\n' > fake/git && chmod +x fake/git
  $ SSH_ASKPASS=/bin/ask GIT_ASKPASS=/bin/ask PATH="$PWD/fake:$PATH" sari fetch five 2> err
  [1]
  $ sed "s|$PWD|ROOT|" err
  core.askPass=
  credential.helper=
  credential.interactive=false
  http.followRedirects=false
  protocol.allow=never
  protocol.https.allow=always
  protocol.file.allow=always
  GIT_ASKPASS=
  GIT_CONFIG_GLOBAL=/dev/null
  GIT_CONFIG_NOSYSTEM=1
  sari: cannot fetch Dir from file://ROOT/dir
  $ PATH=/nowhere "$(command -v sari)" fetch five
  sari: cannot run git: No such file or directory
  [1]

A package fetched with git cannot require a path, so it never reads files
outside its checkout.

  $ mkdir bait && printf 'package Bait\nrequire Json path "../json"\n' > bait/sari.pkg && printf 'x : Int\nx = 1\n' > bait/Bait.sari && repository bait
  $ mkdir four && printf "package Four\nrequire Bait git \"file://$PWD/bait\" \"main\"\n" > four/sari.pkg && sari fetch four 2>&1 | sed "s|$PWD|ROOT|; s|src/[0-9a-f]*/|src/URL/|"
  sari: ROOT/cache/src/URL/07a3149dfd45dee5fb58447ee4e2b4dd20068af6/sari.pkg:2:9: Bait is fetched with git and cannot require Json by path

A package name may not also be a module of the package that requires it.

  $ sari check clash/main.sari
  sari: clash/sari.pkg:2:9: Json is a package
  [1]

Two requirements of one package must agree on its source, and a package must
declare the name it is required by. A ref no branch or tag has is reported.

  $ mkdir eleven && printf "package Eleven\nrequire Http git \"file://$PWD/http.git\" \"main\"\nrequire Nine path \"../nine\"\n" > eleven/sari.pkg && sari fetch eleven 2>&1 | sed "s|$PWD|ROOT|g"
  sari: Http is required as git file://ROOT/http.git main by Eleven and as git file://ROOT/http.git v1 by Nine
  $ mkdir twelve && printf 'package Twelve\nrequire Jason path "../json"\n' > twelve/sari.pkg && sari fetch twelve
  sari: twelve/../json/sari.pkg declares package Json, required as Jason
  [1]
  $ mkdir thirteen && printf "package Thirteen\nrequire Http git \"file://$PWD/http.git\" \"v9\"\n" > thirteen/sari.pkg && sari fetch thirteen 2>&1 | sed "s|$PWD|ROOT|g"
  sari: Http: no commit v9 in file://ROOT/http.git

A file named like a package is not a module and does not clash.

  $ mkdir fourteen && printf 'package Fourteen\nrequire Json path "../json"\n' > fourteen/sari.pkg && touch fourteen/Json && sari fetch fourteen

  $ mkdir other && printf 'package Other\nrequire Json path "../app"\n' > other/sari.pkg
  $ mkdir two && printf 'package Two\nrequire Json path "../json"\nrequire Other path "../other"\n' > two/sari.pkg && sari fetch two
  sari: Json is required as path ../json by Two and as path ../app by Other
  [1]

A manifest is read with the Sari lexer and checked line by line.

  $ mkdir bad && check () { printf -- "$1" > bad/sari.pkg && sari fetch bad; }
  $ check 'package Bad\nrequire json path "x"\n'
  sari: bad/sari.pkg:2:9: expected a package name
  [1]
  $ check 'package Text\n'
  sari: bad/sari.pkg:1:9: Text is a standard module
  [1]
  $ check 'package Bad\nversion "1.0"\n'
  sari: bad/sari.pkg:2:1: expected package or require
  [1]
  $ check 'package Bad\nrequire Json path "/etc"\n'
  sari: bad/sari.pkg:2:19: a package path must be relative
  [1]
  $ check 'package Bad\nrequire Http git "http://example.com/x.git" "v1"\n'
  sari: bad/sari.pkg:2:18: a git URL starts with https:// and holds only letters, digits and - . _ ~ : / @ % +
  [1]
  $ SARI_ALLOW_FILE_URLS= sari fetch app
  sari: app/sari.pkg:4:18: a git URL starts with https:// and holds only letters, digits and - . _ ~ : / @ % +
  [1]
  $ check 'package Bad\nrequire Http git "https://x/a;touch$IFS/tmp/p;.git" "v1"\n'
  sari: bad/sari.pkg:2:18: a git URL starts with https:// and holds only letters, digits and - . _ ~ : / @ % +
  [1]
  $ check 'package Bad\nrequire Json path "a"\nrequire Json path "b"\n'
  sari: bad/sari.pkg:3:9: duplicate require Json
  [1]
  $ check '-- nothing\n'
  sari: bad/sari.pkg: missing package line
  [1]
  $ check 'package Bad\nrequire Http git "https://example.com/x.git" "v1/../main"\n'
  sari: bad/sari.pkg:2:46: a git ref is letters, digits, . _ / and -, without .. or a leading -
  [1]
  $ check 'package Bad\nrequire Http git "https://example.com/x.git" "--upload-pack=x"\n'
  sari: bad/sari.pkg:2:46: a git ref is letters, digits, . _ / and -, without .. or a leading -
  [1]
  $ check 'package Bad\nrequire Http path "{x}"\n'
  sari: bad/sari.pkg:2:19: expected a text without escapes or interpolation
  [1]

A lock line must pin a full commit, so it cannot name a path in the cache, and
it pins each package once.

  $ printf 'Http file://%s/http.git v1 ../../etc\n' "$PWD" > app/sari.lock && sari check app/main.sari
  sari: app/sari.lock:1: cannot read line
  [1]
  $ printf 'Http u v1 %s\nHttp u v2 %s\n' "$evil" "$evil" > app/sari.lock && sari check app/main.sari
  sari: app/sari.lock:2: second line for Http
  [1]

Without a manifest, sari check works as before.

  $ sari check json/Json.sari

sari fetch --locked fills an empty cache with the commits sari.lock pins and
writes nothing. Here Tagged comes from a tag and Steady from a branch, and
both move after the lock is written.

  $ mkdir tagged steady proj
  $ printf 'package Tagged\n' > tagged/sari.pkg && printf 'version : Int\nversion = 1\n' > tagged/Tagged.sari && repository tagged && git -C tagged tag v1
  $ printf 'package Steady\n' > steady/sari.pkg && printf 'count : Int\ncount = 1\n' > steady/Steady.sari && repository steady
  $ printf "package Proj\nrequire Tagged git \"file://$PWD/tagged\" \"v1\"\nrequire Steady git \"file://$PWD/steady\" \"main\"\n" > proj/sari.pkg
  $ printf 'use Tagged\nuse Steady\n\nvalue : Int\nvalue = Tagged.version + Steady.count\n' > proj/main.sari
  $ sari fetch proj && cp proj/sari.lock pinned
  $ tagged=$(grep Tagged pinned | cut -d' ' -f4) steady=$(grep Steady pinned | cut -d' ' -f4)
  $ printf 'version : Int\nversion = 2\n' > tagged/Tagged.sari && git -C tagged commit --quiet -am two && git -C tagged tag -f v1 >/dev/null
  $ printf 'count : Int\ncount = 2\n' > steady/Steady.sari && git -C steady commit --quiet -am two
  $ SARI_CACHE=$PWD/empty sari fetch --locked proj && cmp proj/sari.lock pinned
  $ test -d empty/src/*/$tagged && test -d empty/src/*/$steady
  $ SARI_CACHE=$PWD/empty sari check proj/main.sari

sari update NAME resolves the ref of NAME again and leaves every other pin as
it was, though the branch of Steady moved too.

  $ sari update Tagged proj
  $ test "$(grep Tagged proj/sari.lock | cut -d' ' -f4)" != "$tagged"
  $ test "$(grep Steady proj/sari.lock | cut -d' ' -f4)" = "$steady"
  $ sari update Missing proj
  sari: Missing is not a git dependency of proj
  [1]

A new commit of NAME that requires a package pinned elsewhere at another ref
is reported, and the lock stays as it was.

  $ cp proj/sari.lock updated && git -C steady tag v2
  $ printf "package Tagged\nrequire Steady git \"file://$PWD/steady\" \"v2\"\n" > tagged/sari.pkg && git -C tagged commit --quiet -am three && git -C tagged tag -f v1 >/dev/null
  $ sari update Tagged proj 2> err
  [1]
  $ sed "s|$PWD|ROOT|g" err
  sari: cannot update Tagged: Steady is required as git file://ROOT/steady v2 by Tagged and as git file://ROOT/steady main by Proj
  $ cmp proj/sari.lock updated

sari fetch --locked fails and writes nothing when the lock is missing or does
not match the manifests.

  $ sed -i.bak 's/"v1"/"main"/' proj/sari.pkg && sari fetch --locked proj 2> err
  [1]
  $ sed "s|$PWD|ROOT|g" err
  sari: proj/sari.lock has no line for Tagged file://ROOT/tagged main, run sari fetch
  $ cmp proj/sari.lock updated
  $ mv proj/sari.pkg.bak proj/sari.pkg && printf 'Gone u v1 %s\n' "$steady" >> proj/sari.lock && sari fetch --locked proj
  sari: proj/sari.lock pins Gone, which no manifest requires, run sari fetch
  [1]
  $ rm proj/sari.lock && sari fetch --locked proj
  sari: proj/sari.lock is missing, run sari fetch
  [1]
  $ test -e proj/sari.lock
  [1]

A ref deleted upstream is gone for sari update, though the cache still holds
it. sari fetch --locked trusts a pinned commit: it builds from a cache that
holds it, and fails only when the commit must be downloaded again and no
branch or tag holds it any more.

  $ mkdir gone dropped && printf 'package Gone\n' > gone/sari.pkg && repository gone && git -C gone checkout --quiet -b old && git -C gone commit --quiet --allow-empty -m old && git -C gone checkout --quiet main
  $ printf "package Dropped\nrequire Gone git \"file://$PWD/gone\" \"old\"\n" > dropped/sari.pkg && sari fetch dropped && cp dropped/sari.lock kept
  $ git -C gone branch --quiet -D old
  $ sari fetch --locked dropped && cmp dropped/sari.lock kept
  $ SARI_CACHE=$PWD/fresh sari fetch --locked dropped 2> err
  [1]
  $ sed "s|$PWD|ROOT|g; s|$(cut -d' ' -f4 kept)|COMMIT|" err
  sari: Gone: commit COMMIT of sari.lock is on no branch or tag of file://ROOT/gone
  $ sari update Gone dropped 2> err
  [1]
  $ sed "s|$PWD|ROOT|g" err
  sari: cannot update Gone: Gone: no commit old in file://ROOT/gone
  $ cmp dropped/sari.lock kept

Without DIR, sari fetch, sari fetch --locked and sari update work on the
package that encloses the current directory, so they work from a subdirectory
and write the lock at the package root.

  $ mkdir -p sub/Deep/Er && printf "package Sub\nrequire Steady git \"file://$PWD/steady\" \"main\"\n" > sub/sari.pkg
  $ cd sub/Deep/Er
  $ sari fetch --locked
  sari: ../../sari.lock is missing, run sari fetch
  [1]
  $ sari fetch && sari fetch --locked && sari update Steady
  $ sari update Missing
  sari: Missing is not a git dependency of ../..
  [1]
  $ cd ../../..
  $ cut -d' ' -f1 sub/sari.lock
  Steady
  $ test -e sub/Deep/Er/sari.lock
  [1]

Neither a path dependency nor a fetched git module can bind C functions,
even when imported under an alias.

  $ mkdir foreign libpath libgit
  $ echo 'package Local' > libpath/sari.pkg && echo 'package Remote' > libgit/sari.pkg
  $ echo 'foreign trusted_pure sqrt : Float -> Float = "sqrt"' > libpath/Local.sari
  $ cp libpath/Local.sari libgit/Remote.sari && repository libgit
  $ printf 'package App\nrequire Local path "../libpath"\nrequire Remote git "file://%s/libgit" "main"\n' "$PWD" > foreign/sari.pkg
  $ printf 'use Local as Host, Remote\nf : Float -> Float\nf x = Host.sqrt (Remote.sqrt x)\n' > foreign/main.sari
  $ sari fetch foreign
  $ sari check foreign/main.sari 2> errors
  [1]
  $ sed 's|.*/Remote.sari|Remote.sari|' errors | sort
  Remote.sari:1:1: foreign declarations are only allowed in the bundled standard library
  foreign/../libpath/Local.sari:1:1: foreign declarations are only allowed in the bundled standard library
