---
description: Como acelerar a inferência local de LLMs usando o DFlash (decodificação especulativa) e Flash Attention no llama.cpp, com um experimento prático comparando baseline e ganhos de velocidade.
title: Como acelerar LLMs locais com DFlash e decodificação especulativa
---

Nas últimas semanas, a comunidade [`r/LocalLLaMA`](https://www.reddit.com/r/LocalLLaMA/) tem muita empolgação em torno de dois temas que transformam a inferência local: **decodificação especulativa** (com o projeto chamado *DFlash*) e um melhor gerenciamento do cache de chaves-valor (*KV-cache*). O ponto interessante é que muitos estão conseguindo grandes ganhos de velocidade sem trocar de hardware.

Neste artigo, mostramos como rodar o [Gemma 4](https://www.datacamp.com/pt/tutorial/gemma-4-tutorial) 31B IT localmente em uma única GPU RTX 4090 (24 GB), usando o **BeeLlama.cpp**, um fork do [`llama.cpp`](https://www.datacamp.com/pt/tutorial/llama-cpp-tutorial) que suporta a decodificação especulativa DFlash.

A ideia é simples e justa: rodar o modelo duas vezes, uma sem otimizações (o *baseline*) e outra com as otimizadas ativas, para comparar o ganho de velocidade de forma clara.

## O que é o DFlash?

Em termos simples, o **DFlash** usa um *modelo rascunho* (*draft model*) para prever vários tokens à frente, enquanto o modelo principal *revisa* esses tokens em vez de gerar tudo token por token. Quando muitos tokens do rascunho são aceitos pela revisão, a geração fica muito mais rápida — mantendo uma saída próxima à do modelo original.

No experimento que adaptamos aqui, o DFlash entregou quase **3,7×** de aceleração em certas tarefas, com saídas muito semelhantes ao baseline. O objetivo deste artigo é mostrar a configuração passo a passo, rodar as duas versões e comparar os resultados com clareza.

### Como funciona a decodificação especulativa

A geração padrão de um LLM é lenta porque a maioria dos modelos produz texto **um token por vez**. Cada token depende do anterior, então o modelo precisa avançar passo a passo pela resposta. O DFlash acelera isso usando [decodificação especulativa](https://www.datacamp.com/pt/tutorial/speculative-decoding).

Em vez de pedir ao *modelo principal* para gerar cada token diretamente, um **modelo rascunho** menor prevê primeiro vários tokens futuros. O modelo principal então **revê** esses tokens em um único passo maior:

- Se os tokens estiverem corretos, o modelo principal os aceita e avança.
- Se algum estiver errado, ele corrige a partir daquele ponto e continua normalmente.

Uma forma simples de pensar nisso:

- **Sem DFlash:** o modelo principal escreve um token por vez.
- **Com DFlash:** o modelo rascunho sugere um bloco inteiro de tokens e o modelo principal verifica rapidamente quais deles pode aceitar.

```mermaid
flowchart TD
  A[Token de entrada] --> B{Modelo rascunho<br/>pequeno}
  B -->|Prevê vários tokens| C[Bloco de tokens candidatos]
  C --> D{Modelo principal<br/>revê o bloco}
  D -- Aceita todos --> E[Maior avanço por passo<br/>geração rápida]
  D -- Aceita até N<br/>rejeita após M --> F[Recomeça a revisão<br/>a partir de M + 1]
  E --> G[Saída final]
  F --> G
```

Isso é especialmente útil para tarefas *estruturadas*, como **programação**. Código geralmente segue padrões previsíveis — imports, definições de função, indentação, loops e sintaxe comum. Por isso o modelo rascunho costuma acertar os próximos tokens, permitindo que o modelo principal aceite mais tokens por passo.

## DFlash vs MTP: qual é a diferença?

O **DFlash** e a [Predição Multi-Token (MTP)](./multi-token-prediction-llama-cpp.md) têm o mesmo objetivo: ajudar o modelo a gerar mais de um token por etapa cara de decodificação. A diferença está em *como* eles criam os tokens do rascunho.

| Método | Como funciona | Precisa de modelo extra? | Principal vantagem |
| --- | --- | --- | --- |
| MTP | Usa cabeças embutidas de predição multi-token para prever tokens futuros | Geralmente não precisa de modelo rascunho separado | Configuração mais simples quando o modelo já suporta MTP |
| DFlash | Usa um modelo rascunho DFlash separado para propor blocos maiores de tokens | Sim, um modelo de draft menor | Pode alcançar grandes acelerações em saídas estruturadas, como código |

Em termos simples: o **MTP** geralmente vem *embutido* no próprio modelo. Ele prevê múltiplos tokens futuros usando cabeças internas de predição, então pode ser mais fácil de configurar e mais eficiente em memória quando suportado.

O **DFlash**, por outro lado, usa um modelo rascunho separado. Isso torna a configuração um pouco mais pesada, mas também permite um *draft* mais agressivo. Por isso o DFlash costuma trazer grandes ganhos de velocidade justamente em tarefas estruturadas, nas quais é mais fácil prever os próximos tokens.

## 1. Preparando o ambiente

Recomendamos fortemente rodar esse setup localmente se você tiver uma GPU **RTX 3090** ou **RTX 4090**. Caso contrário, dá para alugar uma GPU em provedores como a RunPod, Vast.ai ou outros.

Para este experimento, o tutorial original usa um *pod* RTX 4090 da RunPod, partindo do template mais recente do PyTorch e fazendo algumas mudanças simples:

- Expôs a porta **8910** para o servidor do llama.cpp;
- Aumentou o armazenamento persistente para **100 GB**;
- Adicionou um token do Hugging Face para acelerar o download dos modelos.

Com essa configuração, o *pod* custa cerca de **US$ 0,70 por hora**, dependendo do preço e da disponibilidade atuais na RunPod.

Depois que o *pod* estiver ativo, abra o JupyterLab pelo dashboard do provedor. Em seguida, inicie um novo terminal e instale as dependências básicas:

```bash
apt update
apt install -y \
  git \
  cmake \
  build-essential \
  curl \
  wget \
  python3-pip
```

## 2. Clonando o BeeLlama.cpp

Agora precisamos clonar o [BeeLlama.cpp](https://github.com/Anbeeld/beellama.cpp), o fork do [`llama.cpp`](https://www.datacamp.com/pt/tutorial/llama-cpp-tutorial) que vamos usar neste setup.

O **BeeLlama.cpp** foi projetado para inferência local em formato [GGUF](https://www.datacamp.com/pt/tutorial/gguf-format) mais rápida, mantendo o fluxo de trabalho familiar do llama.cpp. Você continua com as mesmas ferramentas, incluindo o `llama-server`, mas ganha recursos extras focados em performance: decodificação especulativa DFlash, controle adaptativo de *draft*, e compressão de KV-cache via TurboQuant/TCQ.

Execute os comandos abaixo no seu terminal do JupyterLab:

```bash
git clone https://github.com/Anbeeld/beellama.cpp.git
cd beellama.cpp
```

Isso baixa o repositório e abre a pasta do projeto. **Todos** os comandos de build do próximo passo devem ser executados dentro desse diretório.

## 3. Compilando o BeeLlama.cpp com CUDA

Agora vamos compilar o BeeLlama.cpp com suporte a **CUDA**, para usar a RTX 4090 corretamente.

Neste setup, habilitamos:

- CUDA (`GGML_CUDA=ON`);
- [Flash Attention](https://www.datacamp.com/pt/blog/flash-attention) e suas otimizações nativas de CPU (`GGML_NATIVE=ON`);
- Kernels quantizados de Flash Attention (`GGML_CUDA_FA_ALL_QUANTS=ON`);
- A arquitetura CUDA para 89 (a geração da RTX 4090).

```bash
cmake -B build -DGGML_CUDA=ON -DGGML_NATIVE=ON \
 -DGGML_CUDA_FA=ON -DGGML_CUDA_FA_ALL_QUANTS=ON \
 -DCMAKE_CUDA_ARCHITECTURES=89 \
 -DCMAKE_BUILD_TYPE=Release

cmake --build build -j
```

A compilação pode levar cerca de **20 minutos**. Durante o processo, é normal ver avisos relacionados a TurboQuant, TCQ ou às declarações CUDA do DFlash. No experimento original, trataram-se apenas de avisos e não interromperam o build.

Por fim, copie o binário do servidor para a pasta principal do projeto, para facilitar a execução:

```bash
cp ./build/bin/llama-server ./llama-server
```

## 4. Instalando o CLI do Hugging Face e baixando os modelos

Agora precisamos baixar **dois** arquivos GGUF: o *modelo principal* e o *modelo rascunho* do DFlash.

- O **modelo principal** é aquele que produz a saída final;
- O **modelo rascunho** do DFlash é bem menor e serve apenas para prever tokens à frente do modelo principal. Ele não substitui o modelo principal — ele só acelera a decodificação, porque ainda é o modelo principal quem *revê* e aceita os tokens gerados.

Primeiro, instale o CLI do Hugging Face:

```bash
pip install -U huggingface_hub
```

Depois, crie uma pasta para organizar os arquivos do modelo:

```bash
mkdir -p models
```

Baixe o **modelo principal** Gemma 4 31B IT em GGUF (versão quantizada `Q4_K_S`):

```bash
hf download unsloth/gemma-4-31B-it-GGUF \
  gemma-4-31B-it-Q4_K_S.gguf \
  --local-dir models
```

Em seguida, baixe o **modelo rascunho** do DFlash:

```bash
hf download Anbeeld/gemma-4-31B-it-DFlash-GGUF \
gemma4-31b-it-dflash-Q5_K_M.gguf \
--local-dir models
```

O modelo rascunho do DFlash aparece no Hugging Face como uma arquitetura `dflash-draft`. O arquivo `Q5_K_M` tem cerca de **1,09 GB**, muito menor que o modelo principal de 31B. Isso torna viável carregá-lo junto com o modelo principal para a decodificação especulativa.

## 5. Rodando o Gemma 4 31B sem DFlash (baseline)

Antes de ativar o DFlash, precisamos rodar o Gemma 4 31B normalmente. Isso nos dá um *baseline* de velocidade de geração, uso de VRAM e qualidade da saída. Depois, comparamos esse baseline com a execução usando DFlash para ver o ganho real.

Execute o comando abaixo dentro da pasta `beellama.cpp`:

```bash
./llama-server \
  -m "models/gemma-4-31B-it-Q4_K_S.gguf"  \
  --host 0.0.0.0  \
  --port 8910 \
  -np 1 \
  -ngl all \
  -b 2048 -ub 512 \
  --ctx-size 32768  \
  --cache-type-k q5_0 \
  --cache-type-v q4_1 \
  --flash-attn on \
  --jinja \
  --metrics \
  --log-timestamps \
  --log-prefix \
  --reasoning off \
  --temp 0.7 \
  --top-k 64 \
  --top-p 0.95 \
  --min-p 0.0
```

Esse comando inicia o servidor do modelo na porta **8910**. Como essa porta foi exposta ao criar o *pod*, dá para acessar o modelo direto pelo navegador e testá-lo na interface web do llama.cpp. Assim que o modelo for carregado na GPU, você verá uma mensagem indicando que o servidor está rodando em `0.0.0.0:8910`.

Neste ponto, vale experimentá-lo fazendo perguntas mais longas ou complexas para observar a velocidade média de tokens. No baseline sem DFlash, obtiveram cerca de **41 tokens por segundo**, em média.

## 6. Avaliando o modelo baseline

Com o baseline rodando, precisamos de uma forma simples e *reprodutível* de medir a velocidade de geração. Para isso, usamos três prompts de código e enviamos cada um ao servidor local pelo endpoint de chat completions compatível com OpenAI (`/v1/chat/completions`).

A intenção **não** é criar um benchmark perfeito — queremos apenas um baseline *consistente*, para comparar os mesmos prompts depois, com o DFlash ativado.

Crie um script de teste:

```bash
cat > test_llm_prompts.sh <<'EOF'
#!/usr/bin/env bash

PORT="${1:-8910}"
MODEL="${2:-local-gemma}"
PREFIX="${3:-run}"

URL="http://localhost:${PORT}/v1/chat/completions"

PROMPTS=(
"Write a complete Python task store module. Include a Task dataclass, TaskStatus enum, TaskStore class, add_task, update_task, delete_task, search_tasks, filter_by_status, export_to_json, get_all_tasks, and 5 tests. Return only one complete Python file."

"Write a complete Python key-value report module. Include a KeyValueStore class, set, get, delete, exists, list_keys, filter_by_prefix, export_to_json, load_from_json, and a generate_report function that returns total keys, empty values, prefix counts, and largest value length. Include 5 tests. Return only one complete Python file."

"Write a complete Python doubly linked list module. Include a Node dataclass, DoublyLinkedList class, append, prepend, delete, find, reverse, to_list, from_list, clear, and 5 tests. Return only one complete Python file."
)

echo "Testing server: $URL"
echo "Model: $MODEL"
echo "Output prefix: $PREFIX"

for i in "${!PROMPTS[@]}"; do
  NUM=$((i+1))
  OUT="${PREFIX}_prompt_${NUM}.json"

  echo ""
  echo "Running prompt ${NUM}..."
  echo "Saving to ${OUT}"
  echo "--------------------------------"

  jq -n \
    --arg model "$MODEL" \
    --arg prompt "${PROMPTS[$i]}" \
    '{
      model: $model,
      messages: [
        {
          role: "user",
          content: $prompt
        }
      ],
      max_tokens: 1200,
      temperature: 0.7
    }' | curl -s "$URL" \
      -H "Content-Type: application/json" \
      -d @- | tee "$OUT" | jq '.timings'

  echo "Saved full result to ${OUT}"
done

echo ""
echo "Summary"
echo "--------------------------------"

for f in ${PREFIX}_prompt_*.json; do
  echo "$f"
  jq '{
    model: .model,
    prompt_tokens: .usage.prompt_tokens,
    completion_tokens: .usage.completion_tokens,
    total_tokens: .usage.total_tokens,
    generation_speed_tok_s: .timings.predicted_per_second,
    generation_time_sec: (.timings.predicted_ms / 1000),
    draft_tokens: .timings.draft_n,
    accepted_draft_tokens: .timings.draft_n_accepted
  }' "$f"
done
EOF
```

No macOS ou Linux, torne o script executável:

```bash
chmod +x test_llm_prompts.sh
```

Depois, rode-o contra o modelo baseline (note que usamos `local-gemma-baseline` como nome do modelo nesta execução):

```bash
./test_llm_prompts.sh 8910 local-gemma-baseline baseline
```

Esse script envia os três prompts de geração de código em Python e salva cada resposta completa como um arquivo JSON. Ele também imprime informações úteis sobre o tempo, incluindo tokens de *completion*, velocidade de geração, tempo de geração e os campos relacionados ao rascunho (`draft_n` e `draft_n_accepted`).

A saída completa é longa; abaixo vai um resumo curto dos resultados do baseline:

| Prompt | Tokens de completion | Velocidade de geração | Tempo de geração |
| --- | --- | --- | --- |
| 1 — módulo de task store | 1124 | 40,66 tok/s | 27,64 s |
| 2 — módulo de relatório key-value | 1200 | 40,67 tok/s | 29,51 s |
| 3 — módulo de lista duplamente encadeada | 1200 | 40,72 tok/s | 29,47 s |

Nos três prompts, o modelo baseline foi bastante consistente, em torno de **40,68 tokens por segundo**. Isso nos dá um ponto de referência claro antes de testar os mesmos prompts com o DFlash ativado.

## 7. Rodando o Gemma 4 31B com DFlash

Com o baseline em mãos, rodamos o mesmo modelo novamente com o **DFlash** ativado. Volte ao terminal onde o servidor baseline estava rodando e pare-o com **Ctrl + C**. Em seguida, inicie o servidor otimizado:

```bash
./llama-server \
  -m "models/gemma-4-31B-it-Q4_K_S.gguf" \
  --spec-draft-model "models/gemma4-31b-it-dflash-Q5_K_M.gguf" \
  --spec-type dflash \
  --spec-dflash-cross-ctx 1024 \
  --host 0.0.0.0  \
  --port 8910 \
  -np 1 \
  --kv-unified \
  -ngl all \
  --spec-draft-ngl all \
  -b 2048 -ub 512 \
  --ctx-size 32768 \
  --flash-attn on \
  --cache-ram 0 \
  --no-mmap \
  --mlock \
  --no-host \
  --metrics \
  --log-timestamps \
  --log-prefix \
  --reasoning off \
  --temp 0.7 \
  --top-k 64 \
  --top-p 0.95 \
  --min-p 0.0
```

Esse comando carrega o **mesmo** modelo principal, mas agora também carrega o modelo rascunho do DFlash usando `--spec-draft-model`. Desta vez pode demorar um pouco mais para iniciar, porque tanto o modelo principal quanto o rascunho precisam entrar na memória. Quando estiver totalmente carregado, o servidor de inferência estará novamente em `0.0.0.0:8910`.

As flags mais relevantes relacionadas ao DFlash são:

| Flag | Finalidade |
| --- | --- |
| `--spec-draft-model` | Carrega o modelo rascunho do DFlash |
| `--spec-type dflash` | Ativa a decodificação especulativa DFlash |
| `--spec-dflash-cross-ctx 1024` | Define a janela de *cross-context* usada pelo DFlash |
| `--spec-draft-ngl all` | Offload das camadas do modelo rascunho para a GPU |
| `--kv-unified` | Usa um manuseio unificado do KV entre o modelo principal e o rascunho |

## 8. Avaliando o modelo com DFlash

Volte ao terminal onde está o script de benchmark e rode-o novamente, agora contra o servidor com DFlash ativado (note o nome `local-gemma-dflash`):

```bash
./test_llm_prompts.sh 8910 local-gemma-dflash dflash
```

Usamos os **mesmos três** prompts do teste baseline, o que torna a comparação justa. A única grande diferença é que o servidor agora roda com o modelo rascunho do DFlash ativo.

### Comparando a velocidade de inferência

Aqui vai um resumo curto dos resultados lado a lado:

| Prompt | Velocidade baseline | Velocidade DFlash | Aceleração | Tempo baseline | Tempo DFlash | Tempo economizado |
| --- | --- | --- | --- | --- | --- | --- |
| 1 — módulo de task store | 40,66 tok/s | 130,96 tok/s | 3,22× | 27,64 s | 8,23 s | 19,41 s |
| 2 — módulo de relatório key-value | 40,67 tok/s | 145,68 tok/s | 3,58× | 29,51 s | 8,24 s | 21,27 s |
| 3 — módulo de lista duplamente encadeada | 40,72 tok/s | 153,04 tok/s | 3,76× | 29,47 s | 7,84 s | 21,63 s |

Ao longo dessas três tarefas de código, o DFlash elevou a velocidade de geração de cerca de **40 tok/s para 130–153 tok/s**. Isso dá aproximadamente **3,2× a 3,8×** de aceleração e reduz o tempo de geração de quase **30 segundos para cerca de 8 segundos** por prompt.

### Comparando a qualidade da saída

Como estamos chegando perto de 4× de aceleração em prompts de código, a próxima verificação é a **qualidade** da saída. Para isso, testamos o modelo em tarefas diferentes:

Primeiro, pedimos para gerar um site de portfólio simples para uma pessoa chamada “Abid”. Para um modelo local de 31B rodando em uma única RTX 4090, o resultado foi impressionante — uma estrutura limpa com HTML e estilos utilizáveis.

Depois, pediu-se um diagrama de um pipeline completo de MLOps. O modelo retornou código Mermaid com rótulos, cores e um fluxo completo que funciona de primeira.

Por fim, pediu-se para escrever um blog sobre [Mixture of Experts (MoE)](https://www.datacamp.com/pt/blog/mixture-of-experts-moe) em LLMs. A qualidade continuou boa, mas a velocidade caiu para cerca de **95 tok/s** — ainda bem mais rápida que o baseline, porém mais lenta do que nos prompts de código.

Isso faz sentido: o DFlash funciona melhor quando a saída é **mais previsível**. Tarefas de código costumam seguir padrões claros, então o modelo rascunho acerta mais tokens. Em prompts de escrita criativa ou pesquisa, há menos previsibilidade, o que reduz os tokens aceitos e, consequentemente, o ganho de velocidade.

## Considerações finais

Depois de testar esse setup, fica claro que a **decodificação especulativa**, somada ao melhor gerenciamento do KV-cache, é um dos grandes destaques para inferência local de LLMs.

O maior benefício não está só no número no papel — está no que essa velocidade desbloqueia. Quando um modelo de 31B consegue gerar código a **130–150 tok/s** em uma única RTX 4090, ele começa a ser *prático* como um agente de código local: dá para criá-lo do zero, conectá-lo a servidores MCP, rodar ferramentas `bash`, usar *skills* personalizadas e montar fluxos bem próximos aos agentes de código premium.

Para quem já tem uma RTX 3090 ou 4090, é ainda mais animador. Em vez de pagar por todo assistente de código ou depender totalmente da nuvem, você pode rodar um setup local potente, rápido, privado e flexível — talvez não substituindo *todas* as ferramentas hospedadas para todos os casos, mas chegando bem perto para entusiastas de IA, desenvolvedores e *builders*.

Também vale notar que isso é só o começo. Muita gente já está testando setups parecidos com modelos mais novos, como o Qwen3.6-27B, relatando qualidade ainda melhor. À medida que os modelos evoluem, os rascunhos melhoram e engines de inferência como o BeeLlama.cpp ficam mais otimizadas, a IA local só tende a ficar mais útil.

E, sem dúvida, a melhor parte é a **comunidade** em volta disso. Muitas dessas melhorias vêm de entusiastas que experimentam, fazem benchmarks, aprimoram as ferramentas e compartilham tudo abertamente — o que facilita para o resto de nós replicar o setup e alcançar os mesmos ganhos de performance.

> **Fonte:** este artigo adapta o tutorial *"How to speed up local LLMs with DFlash & speculative decoding"*, publicado na [DataCamp](https://www.datacamp.com/pt/tutorial/how-to-speed-up-local-llms-with-dflash-speculative-decoding) por Abid Ali Awan. Os comandos e flags foram preservados conforme o tutorial original; os números de benchmark são os relatados pelo autor.
