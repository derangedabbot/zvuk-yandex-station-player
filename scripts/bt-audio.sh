#!/bin/sh
ASOUND_BT=/data/local/etc/asound.bt.conf
MAC_FILE=/data/local/etc/bt-audio.mac

restart_audio_stack() {
  killall maind 2>/dev/null
  sleep 4
}

case "$1" in
  scan)
    bluetoothctl power on >/dev/null
    bluetoothctl pairable on >/dev/null
    bluetoothctl --timeout 8 scan on
    ;;
  on)
    MAC="${2:-$(cat "$MAC_FILE" 2>/dev/null)}"
    if [ -z "$MAC" ]; then
      echo "Укажи MAC-адрес: $0 on XX:XX:XX:XX:XX:XX"
      exit 1
    fi
    echo "$MAC" > "$MAC_FILE"
    bluetoothctl power on >/dev/null
    bluetoothctl pairable on >/dev/null
    bluetoothctl pair "$MAC" 2>/dev/null
    bluetoothctl trust "$MAC" >/dev/null
    bluetoothctl connect "$MAC" || exit 1

    cat << ALSA > "$ASOUND_BT"
pcm.!default {
  type asym
  playback.pcm "bt_vol_plug"
  capture.pcm "multi_capture"
}

pcm.bt_vol_plug {
  type plug
  slave.pcm "soft_volume"
}

pcm.soft_volume {
  type softvol
  slave.pcm "bt_plug"
  control {
    name "Master Playback Volume"
    card 0
  }
  min_dB -51.0
  max_dB 0.0
  resolution 256
}

pcm.dmix_spk_plug {
  type plug
  slave.pcm "soft_volume"
}

pcm.bt_plug {
  type plug
  slave.pcm {
    type bluealsa
    device "$MAC"
    profile "a2dp"
  }
}

pcm.multi_capture {
  type multi
  slaves {
    mics     { pcm "hw:0,1"; channels 8 }
    loopback { pcm "hw:0,0"; channels 2 }
  }
  bindings {
    0 { slave mics;     channel 0 }
    1 { slave mics;     channel 2 }
    2 { slave mics;     channel 4 }
    3 { slave mics;     channel 6 }
    4 { slave loopback; channel 0 }
    5 { slave loopback; channel 1 }
  }
}
ALSA

    umount /etc/asound.conf 2>/dev/null
    mount --bind "$ASOUND_BT" /etc/asound.conf
    restart_audio_stack
    echo "Звук и громкость переведены на Bluetooth ($MAC)"
    ;;
  off)
    umount /etc/asound.conf 2>/dev/null
    bluetoothctl disconnect >/dev/null 2>&1
    restart_audio_stack
    echo "Звук возвращён на динамик Станции"
    ;;
  status)
    bluetoothctl devices Connected
    ;;
  *)
    echo "Использование: $0 {scan | on [MAC] | off | status}"
    exit 1
    ;;
esac
