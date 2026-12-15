{
  lib,
  stdenvNoCC,
  fetchurl,
  python312,
  python312Packages,
  makeWrapper,
  models,
  ffmpeg,
  fftw,
  libsndfile,
  libsamplerate,
  openblas,
  lapack,
  postgresql,
  chromaprint,
}:

let
  python = python312;

  # Runtime dependencies mirror requirements/common.txt (the container set;
  # onnxruntime comes from nixpkgs instead of requirements/cpu.txt).
  #
  # Note: rq/redis are gone since v3.x (the queue is Postgres LISTEN/NOTIFY
  # based, see taskqueue/), and pydub/laion-clap/voyager are no longer used.
  degNames = [
    "numpy"
    "scipy"
    "numba"
    "numkong"
    "soundfile"
    "av"
    "flask"
    "flask-cors"
    "requests"
    "scikit-learn"
    "pyyaml"
    "six"
    "rapidfuzz"
    "psycopg2"
    "ftfy"
    "flasgger"
    "sqlglot"
    "google-genai"
    "umap-learn"
    "psutil"
    "onnx"
    "onnxruntime"
    "librosa"
    "soxr"
    "flatbuffers"
    "packaging"
    "protobuf"
    "sympy"
    "httpx"
    "transformers"
    "huggingface-hub"
    "tokenizers"
    "langdetect"
    "pyjwt"
    "argon2-cffi"
    "gunicorn"
    "cryptography"
    "zstandard"
    "wn"
    # mistralai 1.x runtime deps (the SDK itself is vendored below because
    # nixpkgs ships 3.x and the project pins <2.0.0)
    "eval-type-backport"
    "invoke"
    "pydantic"
    "python-dateutil"
    "typing-inspection"
    "opentelemetry-api"
    "opentelemetry-sdk"
    "opentelemetry-exporter-otlp-proto-http"
  ];

  # nixpkgs runs every package's upstream test suite and wires its test-only
  # dependencies into the build. That drags in a multi-GB tree (polars, duckdb,
  # ibis, pyspark, selenium, torch, datasets...) which is useless at runtime and
  # does not even build reliably in the sandbox (flaky concurrency tests).
  # Strip the test suites and keep only the actual build tools.
  stripTestInputs = drv: drv.overridePythonAttrs (old: {
    doCheck = false;
    checkInputs = [ ];
    nativeCheckInputs = [ ];
    nativeBuildInputs = builtins.filter (
      n:
      let
        name = n.pname or n.name or "";
      in
      lib.any (prefix: lib.hasPrefix prefix name) [
        # nixpkgs build/install hooks
        "python"
        "pypa-"
        "wrap-python"
        "ensure-newer"
        "setuptools"
        "pip-"
        "wheel"
        "installer"
        # PEP 517 build backends
        "hatch"
        "flit"
        "poetry"
        "pdm"
        "uv-build"
        "scikit-build"
        "meson"
        "maturin"
        # build-time code generation / native toolchains
        "cython"
        "cffi"
        "numpy"
        "pybind11"
        "nanobind"
        "protobuf"
        "packaging"
        "cmake"
        "ninja"
        "pkg-config"
        "patchelf"
        "rustc"
        "cargo"
        "autoconf"
        "automake"
        "libtool"
        "bison"
        "flex"
        "make"
        "perl"
        "sed"
        "which"
      ]
    ) (old.nativeBuildInputs or [ ]);
  });

  # Only these packages are re-built with their test suites stripped: they are
  # the ones whose checkInputs pull the multi-GB test-only trees (or fail to
  # build in the sandbox). Everything else stays byte-for-byte the nixpkgs
  # build, so it comes straight from the binary cache.
  testInputsToStrip = [
    "httpcore2"
    "httpx2"
    "librosa"
    "narwhals"
    "safetensors"
    "sqlglot"
    "tokenizers"
    "tqdm"
    "transformers"
    "wn"
  ];

  pythonPackages = python312Packages.overrideScope (
    final: prev: lib.genAttrs testInputsToStrip (name: stripTestInputs prev.${name})
  );

  pythonEnv = python.withPackages (_: builtins.map (n: pythonPackages.${n}) degNames);

  # Packages not in nixpkgs (or pinned by the project): installed from
  # pre-fetched wheels because the Nix sandbox has no network access.
  stopwords-wheel = fetchurl {
    url = "https://files.pythonhosted.org/packages/83/39/a4b6e68ba1df2848a28b195ae32626b7a4ae6fb3fd156c078cfdad3ab1dd/stopwords-1.0.2-py2.py3-none-any.whl";
    hash = "sha256-ng327dFmQBG3d19ItBY88cdB4wEQVt4rKccdYopzMbE=";
  };

  # nixpkgs mistralai is 3.x but the project needs >=1.11.1,<2.0.0
  # (requirements/common.txt).
  mistralai-wheel = fetchurl {
    url = "https://files.pythonhosted.org/packages/c9/f9/98d825105c450b9c67c27026caa374112b7e466c18331601d02ca278a01b/mistralai-1.12.4-py3-none-any.whl";
    hash = "sha256-e2n8vDBkNkka0zd/verVJ8nzoM4UXsApvwTGMI/yzKY=";
  };

  pipVendor = stdenvNoCC.mkDerivation {
    pname = "audiomuse-ai-pip-vendor";
    version = "0.1.0";

    dontUnpack = true;

    nativeBuildInputs = [
      python
      python312Packages.pip
      python312Packages.setuptools
      python312Packages.wheel
    ];

    buildPhase = ''
      export HOME=$TMPDIR
      mkdir -p $out/lib/${python.libPrefix}/site-packages

      # Create a directory with properly-named wheels (strip Nix store hash prefix)
      mkdir -p wheels
      cp ${stopwords-wheel} wheels/stopwords-1.0.2-py2.py3-none-any.whl
      cp ${mistralai-wheel} wheels/mistralai-1.12.4-py3-none-any.whl

      # Install from local wheel directory (no network needed)
      ${python}/bin/python -m pip install \
        --no-deps \
        --no-index \
        --find-links wheels/ \
        --target $out/lib/${python.libPrefix}/site-packages \
        --no-cache-dir \
        stopwords==1.0.2 \
        mistralai==1.12.4
    '';

    installPhase = "true";

    meta.description = "Pip-vendored Python packages for AudioMuse-AI";
  };

  # Whole repository minus development-only trees. A whitelist kept breaking
  # whenever a new runtime package/directory appeared at the root (error/,
  # lyrics/, taskqueue/, plugin/, the JSON catalogues...), so anything the
  # application needs at runtime is copied and only the heavy dev folders are
  # left out.
  appSrc = lib.cleanSourceWith {
    src = ./..;
    filter =
      path: type:
      let
        rel = lib.removePrefix (toString ./.. + "/") (toString path);
        top = lib.head (lib.splitString "/" rel);
      in
      !builtins.elem top [
        ".git"
        ".github"
        "test"
        "screenshot"
        "docs"
        "native-build"
        "nix"
        "deployment"
        "scripts"
        "__pycache__"
      ]
      && !(lib.hasSuffix ".pyc" rel);
  };

in
stdenvNoCC.mkDerivation {
  pname = "audiomuse-ai";
  version = "3.8.2";

  src = appSrc;

  nativeBuildInputs = [ makeWrapper ];

  buildInputs = [
    ffmpeg
    fftw
    libsndfile
    libsamplerate
    openblas
    lapack
    postgresql
    chromaprint
  ];

  installPhase = ''
    runHook preInstall

    # Copy application source
    mkdir -p $out/lib/audiomuse-ai
    cp -r . $out/lib/audiomuse-ai/

    # Create wrapper scripts
    mkdir -p $out/bin

    local commonArgs=(
      --prefix PYTHONPATH : "${pythonEnv}/${python.sitePackages}"
      --prefix PYTHONPATH : "${pipVendor}/lib/${python.libPrefix}/site-packages"
      --prefix PYTHONPATH : "$out/lib/audiomuse-ai"
      --prefix PATH : "${lib.makeBinPath [ ffmpeg postgresql chromaprint ]}"
      --set PYTHONUNBUFFERED "1"
      --set EMBEDDING_MODEL_PATH "${models}/model/musicnn_embedding.onnx"
      --set PREDICTION_MODEL_PATH "${models}/model/musicnn_prediction.onnx"
      --set CLAP_AUDIO_MODEL_PATH "${models}/model/model_epoch_36.onnx"
      --set CLAP_TEXT_MODEL_PATH "${models}/model/clap_text_model.onnx"
      --set CLAP_SAE_ENCODER_PATH "${models}/model/dclap_sae_k20_d1024_best_encoder.onnx"
      --set CLAP_SAE_MODEL_PATH "${models}/model/dclap_sae_k20_d1024_best_decoder.onnx"
      --set BEAT_THIS_MODEL_PATH "${models}/model/beat_this_small.onnx"
      --set NEURAL_FINGERPRINT_MODEL_PATH "${models}/model/neural_fingerprint.onnx"
      --set NEURAL_FINGERPRINT_CODEBOOK_PATH "${models}/model/neural_fingerprint_pq.npz"
      --set LYRICS_MODEL_DIR "${models}/model"
      --set HF_HOME "${models}/cache/huggingface"
      --set HF_HUB_OFFLINE "1"
      --set TRANSFORMERS_OFFLINE "1"
    )

    # Flask web server (all gunicorn args passed at runtime by NixOS module)
    makeWrapper ${pythonEnv}/bin/gunicorn $out/bin/audiomuse-ai-flask \
      "''${commonArgs[@]}" \
      --chdir "$out/lib/audiomuse-ai" \
      --add-flags "app:app"

    # Default queue worker
    makeWrapper ${pythonEnv}/bin/python $out/bin/audiomuse-ai-worker-default \
      "''${commonArgs[@]}" \
      --set SERVICE_TYPE "worker" \
      --chdir "$out/lib/audiomuse-ai" \
      --add-flags "-m taskqueue.worker --queue default"

    # High priority queue worker
    makeWrapper ${pythonEnv}/bin/python $out/bin/audiomuse-ai-worker-high \
      "''${commonArgs[@]}" \
      --set SERVICE_TYPE "worker" \
      --chdir "$out/lib/audiomuse-ai" \
      --add-flags "-m taskqueue.worker --queue high"

    # Queue maintenance (stale row cleanup, orphan reclaim)
    makeWrapper ${pythonEnv}/bin/python $out/bin/audiomuse-ai-maintenance \
      "''${commonArgs[@]}" \
      --set SERVICE_TYPE "worker" \
      --chdir "$out/lib/audiomuse-ai" \
      --add-flags "-m taskqueue.maintenance"

    runHook postInstall
  '';

  meta = with lib; {
    description = "AI-powered music analysis and playlist generation";
    homepage = "https://github.com/NeptuneHub/AudioMuse-AI";
    license = licenses.agpl3Only;
    platforms = platforms.linux;
    mainProgram = "audiomuse-ai-flask";
  };
}
