#!/usr/bin/env bash
# Pede vídeos à API, aplica a marca de água e devolve o resultado. Só usa URLs temporários do R2.
set -uo pipefail
: "${API_URL:?}" "${WORKER_SECRET:?}"
auth=(-H "Authorization: Bearer $WORKER_SECRET" -H "Content-Type: application/json")

# largura da marca = 22% da largura do vídeo, já com a rotação aplicada
wm_width() {
  local w h r
  IFS=, read -r w h < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$1")
  r=$(ffprobe -v error -select_streams v:0 -show_entries stream_side_data=rotation -of csv=p=0 "$1" | head -1)
  r=${r#-}
  if [ "$r" = 90 ] || [ "$r" = 270 ]; then w=$h; fi
  echo $(( w * 22 / 100 / 2 * 2 ))
}

while true; do
  job=$(curl -fsS "${auth[@]}" "$API_URL/api/worker/next") || { echo "API indisponível"; exit 1; }
  id=$(jq -r '.job.id // empty' <<<"$job")
  [ -z "$id" ] && { echo "Sem vídeos na fila."; break; }
  echo "A processar o vídeo $id"
  if curl -fsSL -o in.bin "$(jq -r .job.srcUrl <<<"$job")" \
    && ffmpeg -y -loglevel error -i in.bin -i watermark.png \
      -filter_complex "[1:v]scale=$(wm_width in.bin):-1[wm];[0:v][wm]overlay=x=W-w-W*0.04:y=H-h-H*0.10[v]" \
      -map "[v]" -map "0:a?" -c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p -c:a aac -b:a 128k -movflags +faststart out.mp4 \
    && curl -fsS -X PUT -H "Content-Type: video/mp4" --upload-file out.mp4 "$(jq -r .job.putUrl <<<"$job")" \
    && curl -fsS "${auth[@]}" -d "$(jq -c '{outKey: .job.outKey}' <<<"$job")" "$API_URL/api/worker/$id/done" >/dev/null; then
    echo "Vídeo $id pronto"
  else
    curl -fsS "${auth[@]}" -d '{"error":"Falha ao aplicar a marca de água"}' "$API_URL/api/worker/$id/fail" >/dev/null || true
    echo "Vídeo $id falhou"
  fi
  rm -f in.bin out.mp4
done
