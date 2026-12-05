FROM debian:latest

RUN apt-get update && apt-get install -y \
    curl \
    ffmpeg \
    pulseaudio \
    python3-venv \
    tar \
    && rm -rf /var/lib/apt/lists/*


WORKDIR /app


RUN curl -L -o master_me.tar.xz https://github.com/trummerschlunk/master_me/releases/download/1.3.1/master_me-1.3.1-linux-x86_64.tar.xz
RUN tar -xJf master_me.tar.xz --strip-components=1 master_me-1.3.1/master_me-ladspa.so
RUN mkdir -p "/usr/lib/ladspa"
RUN mv master_me-ladspa.so "/usr/lib/ladspa/"
RUN rm -f master_me.tar.xz

RUN python3 -m venv .venv
RUN /app/.venv/bin/pip install \
    piper-tts[http] \
    yt-dlp[default] \
    yt-dlp[deno]
RUN echo 'source /app/.venv/bin/activate' >> /root/.bashrc
ENV PATH="/app/.venv/bin:${PATH}"

CMD ["python3", "-m", "piper.http_server", "--data-dir", "models/", "-m", "en_US-joe-medium"]
