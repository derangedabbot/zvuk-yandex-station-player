#!/bin/sh
LOG=/data/local/tmp/alice-voice.log
MAINLOG=/data/quasar/daemons_logs/maind.log
PAT=/data/local/etc/voice-triggers.txt
STATE=/tmp/alice-voice.last
SPEAK_GUARD=/tmp/alice-voice.guard
COOLDOWN=4
ZVUKD=/data/local/bin/zvukd
ZVUKLOG=/data/local/tmp/zvukd.log
BTAUDIO=/data/local/bin/bt-audio.sh
MAIND=/system/vendor/quasar/maind
export LD_LIBRARY_PATH=/system/vendor/quasar/libs:/system/vendor/quasar/lib

for d in /proc/[0-9]*; do
  pid=${d#/proc/}
  [ "$pid" = "$$" ] && continue
  [ "$pid" = "$PPID" ] && continue
  case "$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null || true)" in
    *"/data/local/bin/alice-voice.sh"*|*"tail -n 0 -F $MAINLOG"*) kill -9 "$pid" 2>/dev/null ;;
  esac
done

alice_cancel() {
  "$ZVUKD" hush >/dev/null 2>&1
  (
    usleep 80000
    printf "c\n"
    usleep 80000
    printf "x\n"
  ) | "$MAIND" --cli >/dev/null 2>&1
}

alice_say() {
  TEXT="$1"
  date +%s > "$SPEAK_GUARD"
  (
    usleep 150000
    printf "c\n"
    usleep 150000
    printf "q\n"
    usleep 150000
    printf "Повтори за мной: %s\n" "$TEXT"
    i=0
    while [ "$i" -lt 80 ] && [ -f "$SPEAK_GUARD" ]; do
      usleep 100000
      i=$((i + 1))
    done
    printf "c\n"
    usleep 100000
    printf "x\n"
  ) | "$MAIND" --cli >/dev/null 2>&1
  rm -f "$SPEAK_GUARD"
}

extract_first() {
  OBJ=$(printf '%s' "$1" | sed -n "s/.*\"$2\":\[{\([^}]*\)}.*/\1/p")
  printf '%s' "$OBJ" | tr ',' '\n' | sed -n "s/.*\"$3\":\"\([^\"]*\)\".*/\1/p" | head -n 1
}

play_smart() {
  QUERY="$1"
  alice_cancel &
  SJSON=$("$ZVUKD" search "$QUERY" 2>/dev/null)

  ARTIST_ID=$(extract_first "$SJSON" "artists" "id")
  ARTIST_TITLE=$(extract_first "$SJSON" "artists" "title")
  PLAYLIST_ID=$(extract_first "$SJSON" "playlists" "id")
  PLAYLIST_TITLE=$(extract_first "$SJSON" "playlists" "title")
  TRACK_TITLE=$(extract_first "$SJSON" "tracks" "title")

  Q_LOW=$(printf '%s' "$QUERY" | tr '[:upper:]' '[:lower:]')
  T_LOW=$(printf '%s' "$TRACK_TITLE" | tr '[:upper:]' '[:lower:]')

  echo "$(date): поиск «$QUERY» -> artist=«$ARTIST_TITLE» ($ARTIST_ID), track=«$TRACK_TITLE», playlist=«$PLAYLIST_TITLE»" >> "$LOG"

  IS_GENRE=0
  case "$Q_LOW" in
    *плейлист*|*подборк*|*фонк*|*рок*|*джаз*|*рэп*|*хип-хоп*|*поп*|*электроник*|*лоу-фай*|*синтвейв*|*шансон*|*блюз*|*классик*|*метал*|*панк*|*инди*|*техно*|*хаус*)
      IS_GENRE=1 ;;
  esac

  if [ "$IS_GENRE" = "1" ] && [ -n "$PLAYLIST_ID" ]; then
    CLEAN_Q=$(printf '%s' "$QUERY" | sed -r 's/^([Пп]лейлист|[Пп]одборку)[[:space:]]+//')
    SJSON_PL=$("$ZVUKD" search "$CLEAN_Q" 2>/dev/null)
    PL_ID=$(extract_first "$SJSON_PL" "playlists" "id")
    PL_TITLE=$(extract_first "$SJSON_PL" "playlists" "title")
    [ -z "$PL_ID" ] && PL_ID="$PLAYLIST_ID" && PL_TITLE="$PLAYLIST_TITLE"
    echo "$(date): запускаю плейлист: «$PL_TITLE» ($PL_ID)" >> "$LOG"
    "$ZVUKD" play-playlist-shuffled "$PL_ID" >> "$ZVUKLOG" 2>&1
    "$ZVUKD" pause >/dev/null 2>&1
    alice_say "Включаю подборку $PL_TITLE"
    "$ZVUKD" resume >/dev/null 2>&1
    return 0
  fi

  IS_TRACK_MATCH=0
  if [ -n "$T_LOW" ] && printf '%s' "$Q_LOW" | grep -qF -- "$T_LOW"; then
    IS_TRACK_MATCH=1
  fi

  if [ -n "$ARTIST_ID" ] && [ "$IS_TRACK_MATCH" = "0" ]; then
    echo "$(date): запускаю исполнителя: «$ARTIST_TITLE» ($ARTIST_ID)" >> "$LOG"
    "$ZVUKD" play-artist "$ARTIST_ID" >> "$ZVUKLOG" 2>&1
    "$ZVUKD" shuffle >/dev/null 2>&1
    "$ZVUKD" pause >/dev/null 2>&1
    alice_say "Включаю $ARTIST_TITLE"
    "$ZVUKD" resume >/dev/null 2>&1
    return 0
  fi

  echo "$(date): ищу трек: «$QUERY»" >> "$LOG"
  "$ZVUKD" play "$QUERY" >> "$ZVUKLOG" 2>&1
  STATUS=$("$ZVUKD" status 2>/dev/null)
  TRACK=$(printf '%s' "$STATUS" | cut -d'|' -f2)

  if [ -z "$TRACK" ] && [ -n "$PLAYLIST_ID" ]; then
    "$ZVUKD" play-playlist-shuffled "$PLAYLIST_ID" >> "$ZVUKLOG" 2>&1
    "$ZVUKD" pause >/dev/null 2>&1
    alice_say "Включаю подборку $PLAYLIST_TITLE"
    "$ZVUKD" resume >/dev/null 2>&1
    return 0
  fi

  [ -z "$TRACK" ] && TRACK="$QUERY"
  "$ZVUKD" queue-clear >/dev/null 2>&1

  FOUND_ARTIST=$(printf '%s' "$TRACK" | awk -F' — ' '{print $1}')
  if [ -n "$FOUND_ARTIST" ]; then
    AJSON=$("$ZVUKD" search "$FOUND_ARTIST" 2>/dev/null)
    AID=$(extract_first "$AJSON" "artists" "id")
    if [ -n "$AID" ]; then
      "$ZVUKD" queue-add-artist "$AID" >/dev/null 2>&1
      "$ZVUKD" shuffle >/dev/null 2>&1
    fi
  fi

  "$ZVUKD" pause >/dev/null 2>&1
  alice_say "Включаю $TRACK"
  "$ZVUKD" resume >/dev/null 2>&1
}

switch_bt() {
  alice_cancel &

  WAS_PLAYING=0
  case "$($ZVUKD status 2>/dev/null)" in
    play\|*) WAS_PLAYING=1; "$ZVUKD" stop >/dev/null 2>&1 ;;
  esac

  case "$1" in
    *[Вв]ыключи*|*[Оо]тключи*|*[Уу]бери*|*[Кк]олонк*)
      echo "$(date): отключаю Bluetooth-наушники" >> "$LOG"
      "$BTAUDIO" off >> "$LOG" 2>&1
      sleep 4
      alice_say "Звук на колонке"
      ;;
    *)
      echo "$(date): подключаю Bluetooth-наушники" >> "$LOG"
      if "$BTAUDIO" on >> "$LOG" 2>&1; then
        sleep 4
        alice_say "Переключаю на наушники"
      else
        sleep 4
        alice_say "Не удалось подключить наушники"
      fi
      ;;
  esac

  if [ "$WAS_PLAYING" = "1" ]; then
    "$ZVUKD" resume-last >> "$ZVUKLOG" 2>&1
  fi
}

hook() {
  PAT_MATCH="$1"
  FULL_LINE="$2"
  echo "$(date): СРАБОТАЛО «$PAT_MATCH» (фраза: «$FULL_LINE»)" >> "$LOG"
  [ -x "$ZVUKD" ] || return 0

  date +%s > /tmp/alice-voice.mute

  case "$PAT_MATCH" in
    *наушник*|*звук\ на\ колонк*) CMD=bt ;;
    *ыключи*|*стоп*|*ватит*)      CMD=stop ;;
    *ауза*)                       CMD=pause ;;
    *родолж*)                     CMD=resume ;;
    *ледующий*|*альше*)           CMD=next ;;
    *азад*|*редыдущ*)             CMD=prev ;;
    *оставь*|*айди*|*ыграй*|ключи) CMD=play ;;
    *)                            CMD=flow ;;
  esac

  if [ "$CMD" = "bt" ]; then
    switch_bt "$FULL_LINE" &
    return 0
  fi

  if [ "$CMD" = "play" ]; then
    QUERY=$(printf '%s' "$FULL_LINE" | sed -r 's/^.*([Вв]ключи|[Пп]оставь|[Нн]айди|[Сс]ыграй)[[:space:]]+//' | tr -d '\r\n')
    if [ -z "$QUERY" ] || [ "$QUERY" = "$FULL_LINE" ]; then
      CMD=flow
    else
      play_smart "$QUERY" &
      return 0
    fi
  fi

  (
    alice_cancel
    usleep 350000
    "$ZVUKD" "$CMD" >> "$ZVUKLOG" 2>&1
  ) &
}

process_phrase() {
  PHRASE=$(printf '%s' "$1" | tr -d '\r\n')
  [ -z "$PHRASE" ] && return 0
  [ -s "$PAT" ] || return 0
  while read -r PATTERN; do
    PATTERN=$(printf '%s' "$PATTERN" | tr -d '\r\n')
    [ -z "$PATTERN" ] && continue
    case "$PATTERN" in \#*) continue ;; esac
    if printf '%s' "$PHRASE" | grep -qF -- "$PATTERN"; then
      NOW=$(date +%s)
      LAST_TS=0; LAST_PAT=""
      [ -f "$STATE" ] && { LAST_TS=$(cut -d'|' -f1 "$STATE"); LAST_PAT=$(cut -d'|' -f2 "$STATE"); }
      if [ "$PATTERN" = "$LAST_PAT" ] && [ $((NOW - LAST_TS)) -lt "$COOLDOWN" ]; then
        return 0
      fi
      echo "$NOW|$PATTERN" > "$STATE"
      hook "$PATTERN" "$PHRASE"
      return 0
    fi
  done < "$PAT"
}

while :; do
  tail -n 0 -F "$MAINLOG" 2>/dev/null | while IFS= read -r LINE; do
    case "$LINE" in
      *"onAliceStateChanged: SPEAKING"*)
        if [ -f /tmp/alice-voice.mute ] && [ ! -f "$SPEAK_GUARD" ]; then
          MUTE_TS=$(cat /tmp/alice-voice.mute 2>/dev/null || echo 0)
          NOW=$(date +%s)
          if [ $((NOW - MUTE_TS)) -le 6 ]; then
            alice_cancel &
          fi
        fi
        ;;
      *"onAliceStateChanged: LISTENING"*)
        if [ -f "$SPEAK_GUARD" ]; then
          rm -f "$SPEAK_GUARD"
        fi
        ;;
      *"onRequestStateChanged: LISTENING, recognizedPhrase='"*|*"onAliceStateChanged: BUSY, recognizedPhrase='"*)
        PHRASE=${LINE#*recognizedPhrase=\'}
        PHRASE=${PHRASE%\'*}
        process_phrase "$PHRASE"
        ;;
    esac
  done
  sleep 2
done
