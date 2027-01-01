FROM debian:latest

RUN apt-get update && apt-get install -y \
    curl \
    pulseaudio \
    python3-venv \
    && rm -rf /var/lib/apt/lists/*


WORKDIR /app

RUN curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.42.0/install.sh | bash && \
    . "/root/.nvm/nvm.sh" && \
    RUN nvm install 26
RUN npm install -g mtranserver@latest

RUN mkdir -p "/root/.config/mtran/server"
RUN ln -s "/app/models-translator/records.json" "/root/.config/mtran/server/records.json"

ENV MT_MODEL_DIR="/app/models-translator"
ENV MT_CPU_ONLY=true

EXPOSE 5001

CMD ["mtranserver", "--host", "0.0.0.0", "--port", "5001", "--no-ui"]
