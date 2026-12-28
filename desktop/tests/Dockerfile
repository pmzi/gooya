# The Linux end-to-end test. From the repo root:
#   docker build -f desktop/tests/Dockerfile -t gooya-linux . && docker run --rm gooya-linux
FROM rust:1-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends libasound2-dev libasound2-plugins libssl-dev \
    pkg-config xvfb xauth x11-xserver-utils x11-utils xdotool pulseaudio pulseaudio-utils python3-tk dbus-x11 openbox
WORKDIR /gooya
COPY vendor/tinyasr vendor/tinyasr
COPY vendor/models vendor/models
COPY Resources/catalog.json Resources/
COPY site/assets/icon-180.png site/assets/
COPY desktop desktop
RUN cd desktop && cargo test --release && cargo build --release
CMD ["desktop/tests/linux.sh"]
