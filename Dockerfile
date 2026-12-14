FROM docker.io/hollowman6/mdbook-pdf:latest@sha256:286f00547e8cf685583a3002e121ecc884d97955b4a52d883719de938e87fc83

COPY --from=docker.io/peaceiris/mdbook:v0.5.0-rust@sha256:e0ff10c13254cfaec545a0d733b594b655667c592e5989d459ebfc01a8ea5273 /usr/bin/mdbook-mermaid /usr/bin/mdbook-mermaid
COPY --from=docker.io/peaceiris/mdbook:v0.5.0-rust@sha256:e0ff10c13254cfaec545a0d733b594b655667c592e5989d459ebfc01a8ea5273 /usr/bin/mdbook-toc /usr/bin/mdbook-toc
