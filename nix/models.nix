{
  lib,
  stdenvNoCC,
  fetchurl,
}:

let
  # Release that hosts the current model set (see Dockerfile: v5.0.0-model)
  modelUrl = "https://github.com/NeptuneHub/AudioMuse-AI/releases/download/v5.0.0-model";
  dclapUrl = "https://github.com/NeptuneHub/AudioMuse-AI-DCLAP/releases/download/v1";
  saeUrl = "https://github.com/NeptuneHub/AudioMuse-AI-SAE/releases/download/v1";

  # Musicnn embeddings/prediction (analysis), neural fingerprint, beat tracker
  musicnnEmbedding = fetchurl {
    url = "${modelUrl}/musicnn_embedding.onnx";
    hash = "sha256-pIrYh5UKVXrvu03N31itSAIhP/X8b7Ue2jUHzXl7ubA=";
  };
  musicnnPrediction = fetchurl {
    url = "${modelUrl}/musicnn_prediction.onnx";
    hash = "sha256-DU543UPGEK7IjAmeQfSolpeX2lrCYS6myiH6qeGkKPM=";
  };
  neuralFingerprint = fetchurl {
    url = "${modelUrl}/neural_fingerprint.onnx";
    hash = "sha256-tlgU2qfafXw96JQlCTbbbkNj94vUHjEPRZfdybRvKVs=";
  };
  neuralFingerprintCodebook = fetchurl {
    url = "${modelUrl}/neural_fingerprint_pq.npz";
    hash = "sha256-iLGmb945pBaHTFGB6OSEI19iGl3GNw8FWVkQ4KMz7Do=";
  };
  beatThis = fetchurl {
    url = "${modelUrl}/beat_this_small.onnx";
    hash = "sha256-DMtvEwlCbMeFTsU1NB49prA1WiKKY2dclxvePpP9lQY=";
  };

  # CLAP: DCLAP audio student model (ONNX + external data) and text encoder
  clapAudio = fetchurl {
    url = "${dclapUrl}/model_epoch_36.onnx";
    hash = "sha256-F4YEA/j8kK/4rAYyoHQeteWNjAsK0vzlztlnJ0sOqXE=";
  };
  clapAudioData = fetchurl {
    url = "${dclapUrl}/model_epoch_36.onnx.data";
    hash = "sha256-KnNbI8Kq17Etn/yFM0zrzGWcB2ltL/YOLjeNoott9lc=";
  };
  clapText = fetchurl {
    url = "${modelUrl}/clap_text_model.onnx";
    hash = "sha256-IA1I85Bf8fJyr1AG3ZhR+UBxp93k6v2cB7wJxaxlpxQ=";
  };

  # SAE concept-steering encoder/decoder graphs
  saeEncoder = fetchurl {
    url = "${saeUrl}/dclap_sae_k20_d1024_best_encoder.onnx";
    hash = "sha256-2BcjzH0UVmBX6LGZ8rxOo+oeLKenlSmkDz/NU5n5dvY=";
  };
  saeDecoder = fetchurl {
    url = "${saeUrl}/dclap_sae_k20_d1024_best_decoder.onnx";
    hash = "sha256-exbuBseYEGZK6gJuK20ptl22jXVth77oioVaHiz/y/Y=";
  };

  # Lyrics pipeline bundles: Whisper-small ASR, Silero VAD, gte embeddings
  lyricsWhisper = fetchurl {
    url = "${modelUrl}/lyrics_model_whisper.tar.gz";
    hash = "sha256-+p9IJeGpGDlMGmOwy3ykOrHfi+kDVa0D56+V7j0/FRE=";
  };
  lyricsSileroVad = fetchurl {
    url = "${modelUrl}/lyrics_model_silero_vad.tar.gz";
    hash = "sha256-ZeXlw9e/XlvHxHv0K7vmadv6FZVDvUdeDCPO06p6w7Q=";
  };
  lyricsGte = fetchurl {
    url = "${modelUrl}/lyrics_model_gte_vnni.tar.gz";
    hash = "sha256-X4pJyHPHYvAajaeQ9B+Z29qsbx8g1MCi26QHzMYMx8w=";
  };

  # HuggingFace cache (trimmed to the roberta-base tokenizer at install time)
  huggingfaceModels = fetchurl {
    url = "${modelUrl}/huggingface_models.tar.gz";
    hash = "sha256-AqeNbkI0BMcnEWj3QPF+Q9vBCUf3Rt/EIFZwinRsyz0=";
  };

  # Fetchers copied under their plain names: fetchurl store names carry a
  # hash prefix, so pass the mapping through the build environment.
  plainModels = {
    "musicnn_embedding.onnx" = musicnnEmbedding;
    "musicnn_prediction.onnx" = musicnnPrediction;
    "neural_fingerprint.onnx" = neuralFingerprint;
    "neural_fingerprint_pq.npz" = neuralFingerprintCodebook;
    "beat_this_small.onnx" = beatThis;
    "model_epoch_36.onnx" = clapAudio;
    "model_epoch_36.onnx.data" = clapAudioData;
    "clap_text_model.onnx" = clapText;
    "dclap_sae_k20_d1024_best_encoder.onnx" = saeEncoder;
    "dclap_sae_k20_d1024_best_decoder.onnx" = saeDecoder;
  };
in
stdenvNoCC.mkDerivation {
  pname = "audiomuse-ai-models";
  version = "5.0.0";

  dontUnpack = true;

  passAsFile = [ "modelMap" ];
  modelMap = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: path: "${name} ${path}") plainModels
  );

  installPhase = ''
    runHook preInstall

    mkdir -p $out/model $out/cache/huggingface

    while read -r name path; do
      cp "$path" "$out/model/$name"
    done < "$modelMapPath"

    # Lyrics bundles unpack straight into $out/model:
    #   whisper-small-onnx/, silero_vad.onnx, gte-multilingual-base-int8.onnx
    #   and gte-multilingual-base/
    tar -xzf ${lyricsWhisper} -C $out/model
    tar -xzf ${lyricsSileroVad} -C $out/model
    tar -xzf ${lyricsGte} -C $out/model

    # HuggingFace cache: keep only the roberta-base tokenizer (the only HF
    # artefact loaded at runtime, by tasks/clap_analyzer.py) and drop the
    # multi-GB model weights, mirroring the Dockerfile trim.
    tar -xzf ${huggingfaceModels} -C $out/cache/huggingface
    hub_dir="$out/cache/huggingface/hub"
    rm -rf "$hub_dir/models--bert-base-uncased" "$hub_dir/models--facebook--bart-base"
    if [ -d "$hub_dir/models--roberta-base" ]; then
      find "$hub_dir/models--roberta-base/blobs" -type f -size +10M -delete
      find "$hub_dir/models--roberta-base/snapshots" \
        \( -name "model.safetensors" -o -name "pytorch_model.bin" \) -delete
    fi

    runHook postInstall
  '';

  meta = with lib; {
    description = "Pre-trained ML models for AudioMuse-AI";
    homepage = "https://github.com/NeptuneHub/AudioMuse-AI";
    license = licenses.free;
    platforms = platforms.all;
  };
}
