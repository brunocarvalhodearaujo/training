---
description: Rode o Qwen3.6 27B em uma RTX 3090 e veja como a Predição Multi-Token (MTP) com o llama.cpp quase dobra a velocidade de inferência local sem trocar de GPU ou reduzir o modelo, mantendo a qualidade da saída praticamente intacta.
title: Como acelerar LLMs locais com Multi-Token Prediction (MTP) no llama.cpp
---

E se você pudesse deixar modelos de linguagem grandes mais rápidos **sem trocar de GPU, mudar de máquina ou recorrer a um modelo menor**? É exatamente isso que vamos testar neste guia usando a **Predição Multi-Token**, também conhecida como *Multi-Token Prediction* (ou simplesmente **MTP**).

No meu benchmark, o mesmo modelo Qwen3.6 27B na mesma configuração RunPod com RTX 3090 passou de cerca de **38 tokens/s para 65 tokens/s** após ativar o MTP. Isso representa um aumento de **1,71×**, ou aproximadamente **71% a mais de throughput**, sem perda visível na qualidade da saída.

Neste guia, vamos:

- Configurar uma máquina RunPod com RTX 3090;
- Clonar e trocar para o branch do MTP do llama.cpp;
- Compilar o llama.cpp com suporte a CUDA;
- Baixar o modelo Qwen3.6 27B em GGUF habilitado para MTP;
- Rodar o modelo sem MTP para ter a velocidade de base;
- Ativar o MTP e testar o modelo novamente;
- Comparar a velocidade de geração de tokens com e sem MTP;
- Ver o TurboQuant como próximo passo para otimizações adicionais.

## O que é Multi-Token Prediction?

A maioria dos LLMs gera texto **um token por vez**. O modelo prevê o próximo token, adiciona-o ao contexto e repete o processo. É confiável, mas pode ser lento porque cada novo token normalmente exige outra etapa de decodificação.

A **Multi-Token Prediction** muda isso permitindo que o modelo olhe adiante e proponha vários tokens futuros em vez de apenas um. Esses tokens propostos são então validados pelo processo principal de decodificação: se as previsões estiverem corretas, o modelo aceita vários tokens de uma vez; se um token estiver errado, o modelo volta ao caminho normal a partir daquele ponto.

Na prática, o MTP funciona como um *mecanismo de rascunho embutido*. O modelo rascunha alguns próximos tokens prováveis, verifica-os e mantém os válidos. Quanto mais tokens de rascunho forem aceitos, menos etapas completas de decodificação são necessárias — o que aumenta os *tokens por segundo* sem alterar a qualidade final da saída.

Em termos simples:

- **Sem MTP:** geramos token 1 → token 2 → token 3.
- **Com MTP:** rascunhamos vários tokens → verificamos-os → aceitamos os válidos em conjunto.

```mermaid
flowchart TD
    A[Token de entrada] --> B{Modelo<br/>gera um token por vez}
    B -->|Sem MTP| C[Passo lento:<br/>um token por etapa]
    A --> D{Heads de MTP<br/>embutidas}
    D -->|Prevê vários tokens| E[Bloco de candidatos]
    E --> F{Verificação principal}
    F -- Aceita todos | G[Aceita o bloco inteiro<br/>avanço rápido]
    F -- Aceita até N<br/>rejeita após M | H[Recomeça a verificação<br/>a partir de M + 1]
    G --> I[Saída final]
    H --> I
```

É por isso que o MTP pode deixar a inferência local de LLMs muito mais ágil. Em vez de forçar o modelo a avançar um micro passo de cada vez, ele permite que o modelo *salte* com segurança sempre que suas previsões de rascunho estiverem corretas.

Como no caso do DFlash, **não é preciso um modelo de rascunho externo**. As próprias *heads* de predição multi-token embutidas no modelo geram os tokens candidatos, o que simplifica a configuração e economiza memória em comparação com uma abordagem que exigiria um segundo modelo de *draft*.

![Sem MTP vs com MTP](https://media.datacamp.com/cms/image11-28dc82.png?w=802)

Em ferramentas como o llama.cpp e implementações no estilo [vLLM](https://www.datacamp.com/pt/tutorial/vllm), isso se relaciona de perto com a [*decodificação especulativa*](https://www.datacamp.com/pt/tutorial/speculative-decoding): tokens de rascunho só são aceitos quando batem com a saída do *verificador*. A diferença-chave aqui é que o MTP não depende de um modelo de rascunho externo — ele usa as heads internas do próprio modelo.

## 1. Configurando uma máquina RunPod RTX 3090

Para este guia, usei uma instância de GPU da RunPod com uma **RTX 3090**. Você pode usar outra GPU compatível com CUDA, mas os resultados de benchmark aqui são baseados na RTX 3090.

Antes de fazer o *deploy* do pod, edite as configurações do template:

- Aumente o tamanho do disco do volume para **100 GB**;
- Adicione uma porta HTTP extra: **8910**;
- Adicione uma variável de ambiente chamada `HF_TOKEN` e defina-a como o seu token de acesso do Hugging Face.

A porta HTTP extra permite acessar o servidor e a Web UI do llama.cpp direto no navegador. O token do Hugging Face ajuda a autenticar o download e pode melhorar a velocidade, principalmente para arquivos GGUF grandes.

![Configuração do RunPod](https://media.datacamp.com/cms/78c48da9e1281fc82fa5e804b0b8d0d7.png?w=749)

Depois de atualizar o template, faça o *deploy* do pod. Quando estiver rodando, aguarde a RunPod liberar acesso ao JupyterLab. Abra o JupyterLab e inicie um novo terminal.

## 2. Clonando e trocando para o branch do MTP

Em seguida, vá para o diretório de workspace onde vamos instalar e compilar o llama.cpp:

```bash
cd /workspace
```

Clone o repositório do [llama.cpp](https://www.datacamp.com/pt/tutorial/llama-cpp-tutorial):

```bash
git clone --depth 1 https://github.com/ggml-org/llama.cpp.git
cd llama.cpp
```

As mudanças de MTP ainda estavam sendo testadas por meio de um *pull request* dedicado no llama.cpp, então buscamos e alternamos para esse branch para usar a implementação mais recente do MTP antes que ela entrasse no *build* principal.

Busque o branch do MTP localmente:

```bash
git fetch origin pull/22673/head:mtp-pr
git checkout mtp-pr
```

Isso troca seu build local do llama.cpp para a versão com MTP habilitado, que usaremos no restante do guia.

![Trocando o build do llama.cpp para a versão com MTP](https://media.datacamp.com/cms/043425fd65d27dc2f0c862a6b35d95ac.png?w=624)

## 3. Compilando o llama.cpp com suporte a CUDA

Agora que você está no branch com MTP, compile o llama.cpp com suporte a **CUDA**. Assim, o modelo usa a GPU RTX 3090 em vez de rodar a inferência apenas no CPU.

Execute a configuração do *build* do CMake:

```bash
cmake -B build -DGGML_CUDA=ON -DCMAKE_BUILD_TYPE=Release
```

Depois compile os dois *targets* de que precisamos neste guia:

```bash
cmake --build build --target llama-cli llama-server -j
```

Isso compila:

- **`llama-cli`** para testes rápidos via linha de comando;
- **`llama-server`** para iniciar um servidor compatível com OpenAI, acessível pelo navegador.

Quando o *build* terminar, copie o binário `llama-server` para o diretório principal do llama.cpp:

```bash
cp ./build/bin/llama-server ./llama-server
```

Isso facilita rodar o servidor a partir da raiz do projeto nas próximas etapas.

## 4. Baixando o modelo Qwen3.6 27B habilitado para MTP

Agora vamos baixar o modelo **Qwen3.6 27B** em GGUF que usaremos nos testes. Vamos rodá-lo primeiro sem MTP e depois com MTP habilitado, para comparar a diferença de velocidade.

Primeiro, instale as ferramentas de download do Hugging Face:

```bash
pip install -U "huggingface_hub[hf_xet]" hf-xet hf_transfer
```

Depois, ative downloads mais rápidos no Hugging Face:

```bash
export HF_HUB_ENABLE_HF_TRANSFER=1
```

Isso ajuda a acelerar o download de modelos grandes, especialmente arquivos GGUF.

Agora crie um diretório dedicado para o modelo:

```bash
mkdir -p /workspace/models/qwen3.6-mtp
```

Baixe o modelo Qwen3.6 27B em GGUF habilitado para MTP:

```bash
hf download froggeric/Qwen3.6-27B-MTP-GGUF \
 Qwen3.6-27B-Q4_K_M-mtp.gguf \
 --local-dir /workspace/models/qwen3.6-mtp
```

![Qwen3.6-27B baixado com sucesso](https://media.datacamp.com/cms/4210927f779afb63e76b2f05876fed5d.png?w=624)

## 5. Rodando o Qwen3.6 27B sem MTP habilitado (baseline)

Chegamos à parte principal: testar a velocidade do modelo antes e depois de ativar o MTP.

Primeiro, vamos rodar o modelo **sem MTP**. Isso dá uma linha de base limpa para compararmos depois. Usamos o mesmo modelo, a mesma GPU, o mesmo tamanho de contexto e as mesmas configurações do servidor — a única mudança relevante no próximo passo será ativar o MTP.

Volte ao diretório `llama.cpp`:

```bash
cd /workspace/llama.cpp
```

Inicie o servidor sem MTP:

```bash
./llama-server \
-m "/workspace/models/qwen3.6-mtp/Qwen3.6-27B-Q4_K_M-mtp.gguf" \
--alias qwen3.6-27b-no-mtp \
--host 0.0.0.0 \
--port 8910 \
-ngl 99 \
-c 100000 \
--cache-type-k q8_0 \
--cache-type-v q8_0 \
-np 1 \
-b 2048 \
-ub 512 \
-t 8 \
-fa on \
--temp 0.7 \
--top-k 20 \
--top-p 0.95 \
--repeat-penalty 1.1 \
--metrics
```

Isso inicia um servidor do llama.cpp compatível com OpenAI na porta **8910**. O modelo pode levar um pouco para carregar porque o servidor precisa colocar os pesos na memória da GPU. Quando tudo estiver pronto, o terminal mostrará que o servidor está disponível naquela porta.

Como expusemos essa porta ao configurar o template da RunPod, não é preciso ajustar mais nada. Volte ao painel do RunPod e clique no link associado à porta 8910. Isso abrirá a Web UI do llama.cpp no seu navegador, já com o modelo local carregado.

A partir daí, você pode começar a testar prompts direto no navegador, como em uma interface de chat. No meu teste de base, o modelo gerou respostas a cerca de **38,86 tokens/s** sem MTP. Mesmo com prompts mais complexos, a velocidade ficou nessa faixa — já um resultado utilizável para um modelo de 27B rodando em uma RTX 3090, considerando que a GPU é mais antiga e tem VRAM limitada comparada a placas de datacenter mais novas.

## 6. Rodando o Qwen3.6 27B com MTP habilitado

Agora vamos rodar o mesmo modelo novamente, mas desta vez com **MTP ativado**. Volte ao terminal onde o servidor está rodando e interrompa-o:

```bash
CTRL + C
```

O ponto importante aqui é que não vamos mudar o modelo, a GPU, a quantização nem a maior parte das *configs* de runtime. Só acrescentamos duas flags do MTP:

- **`--spec-type mtp`** — indica ao llama.cpp para usar *speculative decoding* no modo MTP;
- **`--spec-draft-n-max 3`** — define o número máximo de tokens de rascunho em **3**, ou seja, o modelo pode tentar antecipar até três tokens antes da verificação.

![MTP habilitado](https://media.datacamp.com/cms/a4f4f1d3d03ec87c57cb93a977c474b5.png?w=624)

Agora inicie o servidor novamente, com MTP habilitado:

```bash
./llama-server \
-m "/workspace/models/qwen3.6-mtp/Qwen3.6-27B-Q4_K_M-mtp.gguf" \
--alias qwen3.6-27b-mtp \
--host 0.0.0.0 \
--port 8910 \
-ngl 99 \
-c 100000 \
--spec-type mtp \
--spec-draft-n-max 3 \
--cache-type-k q8_0 \
--cache-type-v q8_0 \
-np 1 \
-b 2048 \
-ub 512 \
-t 8 \
-fa on \
--temp 0.7 \
--top-k 20 \
--top-p 0.95 \
--repeat-penalty 1.1 \
--metrics
```

Quando o servidor estiver pronto, atualize a página do navegador — se não reconectar automaticamente, feche e reabra o link da porta 8910 no painel do RunPod. Agora teste o modelo novamente com os mesmos tipos de prompts.

![Testando o Qwen3.6 com MTP](https://media.datacamp.com/cms/db6ce3e7685007bf02552a4fbbdfd04d.png?w=802)

Com o MTP habilitado, a velocidade aumentou visivelmente. Para um prompt simples de saudação, o modelo chegou a cerca de **65–67 tokens/s**. Em comparação com a linha de base de 38,86 tokens/s, é um ganho expressivo por apenas duas flags na linha de comando.

Para um prompt mais complexo, como pedir ao modelo para criar um jogo simples em Python, a velocidade ficou um pouco menor, mas ainda assim bem acima da linha de base sem MTP: cerca de **56–61 tokens/s** — um ótimo resultado para um modelo 27B em uma RTX 3090.

No geral, ativar o MTP elevou o Qwen3.6 27B de cerca de **38 tokens/s para 65 tokens/s** na configuração RunPod com RTX 3090. Isso dá um ganho de **1,71×**, ou aproximadamente **71% a mais de throughput**, sem trocar de hardware ou reduzir o modelo.

### Comparando as flags do MTP

Para ativar o MTP no llama.cpp, bastam duas flags:

| Flag | Finalidade |
| --- | --- |
| `--spec-type mtp` | Ativa a *decodificação especulativa* no modo Multi-Token Prediction |
| `--spec-draft-n-max 3` | Define o número máximo de tokens de rascunho (neste caso, 3) |

A primeira indica ao llama.cpp que deve usar *speculative decoding* no modo MTP. A segunda define quantos tokens o modelo pode tentar antecipar antes da verificação — neste benchmark, o valor foi **3**.

## 7. Recomendação: mais velocidade com TurboQuant

O benchmark deste guia usa a configuração original de MTP do llama.cpp, sem adicionar *TurboQuant*, *patches* customizados ou outras otimizações de runtime. Isso mantém o teste simples, reproduzível e focado no ganho ao ativar apenas o MTP.

Para ir além, a próxima otimização a explorar é **MTP junto com TurboQuant**. O MTP aumenta o *throughput* permitindo aceitar múltiplos tokens previstos, enquanto o TurboQuant reduz a pressão de memória do KV-cache durante a inferência. Isso é especialmente útil para modelos maiores, prompts de longo contexto e GPUs como a RTX 3090, em que largura de banda e VRAM podem virar gargalo.

Por isso, alguns resultados da comunidade [`r/LocalLLaMA`](https://www.reddit.com/r/LocalLLaMA/) mostram mais tokens/s do que este guia. Esses *setups* costumam combinar MTP com TurboQuant, builds com *patches*, configurações diferentes de KV-cache ou GPUs mais rápidas. Como este tutorial busca um benchmark limpo só com MTP, trate o TurboQuant como o próximo experimento recomendado — não parte da configuração atual.

## Perguntas frequentes sobre Multi-Token Prediction

<details>
<summary>Preciso de um modelo de rascunho separado para MTP?</summary>

**Não.** No Qwen3.6 27B, o MTP já vem embutido no próprio modelo, então não é necessário um segundo modelo.
</details>

<details>
<summary>Quanto o MTP deixa o modelo mais rápido?</summary>

**Na nossa configuração com RunPod e RTX 3090, ativar o MTP elevou a velocidade de geração de ~38 tokens/s para ~65 tokens/s — um ganho de 1,71×, ou ~71% a mais de throughput.**
</details>

<details>
<summary>Qual a diferença entre MTP e *speculative decoding*?</summary>

**O MTP no llama.cpp é uma forma de *speculative decoding*. Tokens de rascunho gerados pelas próprias heads de MTP do modelo só são aceitos se passarem na verificação. A diferença-chave em relação ao *speculative decoding* tradicional é que não é preciso um modelo de rascunho externo.**
</details>

<details>
<summary>Consigo velocidades ainda maiores além do MTP?</summary>

**Sim. Combinar MTP com TurboQuant, que reduz a pressão do KV-cache durante a inferência, é o próximo passo recomendado para mais ganhos de velocidade, especialmente em GPUs com menos memória como a RTX 3090.**
</details>

## Considerações finais

Tenho acompanhado os posts na comunidade [`r/LocalLLaMA`](https://www.reddit.com/r/LocalLLaMA/) e é incrível ver o quanto a inferência local evoluiu. Muita gente já roda modelos como o Qwen3.6 27B como *agentes de código* locais, até em GPUs antigas com VRAM limitada. Alguns também rodam setups parecidos em Mac, com resultados realmente impressionantes.

Depois de testar o MTP, dá para entender o entusiasmo. Com o mesmo modelo e a mesma RTX 3090, ativar a Multi-Token Prediction elevou a velocidade de geração de cerca de **38 tokens/s para 65 tokens/s**. É quase o dobro de performance sem trocar de GPU ou reduzir o modelo.

Este guia focou em uma configuração simples e reproduzível de MTP com o llama.cpp, mas isso é só o começo. O próximo passo é experimentar quantizações GGUF melhores, MTP junto com TurboQuant e ajustes finos de runtime para ver até onde conseguimos levar a velocidade da inferência local.

O mais empolgante é o que isso significa para *agentes de código* locais: você roda modelos poderosos no seu próprio hardware, reduz custo por consulta, mantém seu código privado e usa um assistente de código em IA sem depender totalmente de APIs na internet. LLMs locais estão ficando mais rápidos, práticos e muito mais úteis do que eram até pouco tempo atrás.

> **Fonte:** este artigo adapta o tutorial *"Tutorial de Multi-Token Prediction: como acelerar LLMs"*, publicado na [DataCamp](https://www.datacamp.com/pt/tutorial/multi-token-prediction-llama-cpp) por Abid Ali Awan. Os comandos e flags foram preservados conforme o tutorial original; os números de benchmark são os relatados pelo autor.
