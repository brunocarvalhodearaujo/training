---
name: markdown-deslop
description: Reescreve arquivos markdown removendo marcas de texto gerado por IA (slop) — hooks artificiais, adjetivos de marketing, tríades, conclusões redundantes — e adeqüando o texto ao padrão de escrita do repositório, calibrado nos arquivos de `src/`. Use quando pedirem para humanizar, reescrever ou revisar um doc markdown que soa genérico/artificial, ou antes de publicar notas no wiki.
argument-hint: Caminho do arquivo markdown a reescrever.
disable-model-invocation: true
---

## Quando usar

- O usuário pedir para "reescrever sem parecer IA", "humanizar", "tirar o slop" ou "deixar no meu estilo" um arquivo markdown.
- Um texto gerado por LLM (intro com hype, adjetivos de marketing, estrutura simétrica demais) precisar ser publicado nas notas do repositório.
- Você mesmo tiver gerado um doc longo e quiser revisá-lo antes de commitar.

**Não** use para alterar fatos, comandos ou conteúdo técnico — esta skill só mexe em voz e estrutura. Também não use para "melhorar" texto que já está no estilo do autor.

## Workflow

### 1. Ler o alvo e calibrar no corpus

Leia o arquivo alvo inteiro. Depois leia 2-3 arquivos irmãos do mesmo diretório para capturar as convenções locais. O corpus canônico deste repositório é `src/`:

- `src/fundamentos/` — notas de referência curtas, definição factual na primeira frase.
- `src/devops/` — manuais de comando: intro imperativa + bloco de código + bullets de caveat.
- `src/javascript/` — tutoriais passo a passo com código destrinchado linha a linha.

### 2. Diagnosticar o slop

Procure estas marcas no texto alvo:

| Categoria | Marcas típicas | O que fazer |
|---|---|---|
| Abertura artificial | "No mundo atual…", "Com a crescente demanda…", "Prepare-se para…", hooks de pergunta retórica em série | Substituir por definição factual na primeira frase ("O X é um…") |
| Adjetivos de marketing | revolucionário, poderoso, robusto, incrível, de ponta, seamless | Cortar o adjetivo ou trocar por fato verificável |
| Tríades e simetria mecânica | "rápido, escalável e eficiente"; todo parágrafo com o mesmo comprimento; bullets sempre em grupos de 3 | Variar o ritmo, fundir frases, cortar o que é enfeite |
| Construção espelhada | "Não apenas X, mas também Y" repetida | Reescrever como afirmação simples |
| Burocracia de transição | "É importante notar que", "Vale mencionar que", "Além disso," iniciando vários parágrafos | Remover — a frase seguinte já carrega o conteúdo |
| Conclusão redundante | Seção "Conclusão"/"Em resumo" que repete o corpo do texto | Cortar, ou colar 1-2 frases ao fim da última seção |
| Emojis e entusiasmo | 🚀, ✅, "uma jornada incrível" | Remover — o corpus não usa |
| Perfeição estéril | Prosa polida e impessoal demais | Não polir em excesso: preserve frases francas |

Regra de densidade: nenhuma construção isolada é proibida. O corpus usa "Você já se perguntou…?" uma vez (em `src/javascript/download-de-imagem-da-wikipedia-com-streams-em-node.md`). O problema é repetição e densidade, não a frase em si.

### 3. Reescrever no padrão do repositório

Padrões observados em `src/` — aplique-os ao reescrever:

- **Definição primeiro.** A primeira frase define o termo, sem aquecimento: "O Git é um sistema de controle de versão distribuído amplamente utilizado para gerenciar projetos de software."
- **Ordem das seções**: definição → conceitos ("O que é X?", "Como funciona X?") → comandos e exemplos práticos → tabelas de referência → "Dúvidas Frequentes" (opcional) → "Referências" com links.
- **Comandos**: intro imperativa seguida de bloco de código — "Para encerrar um container em execução, utilize o comando abaixo:" — e caveats como bullets depois do código ("É possível forçar a exclusão usando `-f`", "Caso o container esteja em execução…").
- **Tabelas** para catálogos: métodos HTTP, status codes, componentes, sintomas×ações. Formato `| --- | --- |`.
- **Voz**: impessoal na maior parte; "você" quando instrui. Expressões recorrentes do autor: "Vale lembrar que", "Perceba que", "A mágica acontece com". Metáfora só quando carrega explicação (o mapa de carreira como RPG), nunca como decoração.
- **Termos técnicos em inglês** ficam em inglês (stream, chunk, backpressure); itálico na primeira ocorrência quando forem jargão traduzido (*chunks*).
- **Código**: fences com identificador de linguagem; placeholders em `[colchetes]` (ex.: `[nome_do_container]`).
- **Imperfeições humanas naturais não são alvo de edição** — não corrija estilo do autor ao reescrever outro trecho, e não insira erros deliberados no texto novo.

### 4. Preservar o que não é prosa

- Nunca alterar blocos de código, comandos, paths, URLs, saídas de terminal e diagramas mermaid.
- Manter hierarquia de headings, links internos relativos e imagens.
- Fato acima de estilo: não inventar conteúdo e não remover informação técnica. Se o texto slop estiver factualmente raso, sinalize ao usuário em vez de completar adivinhando.

### 5. Revisar

Percorra a checklist abaixo e faça uma leitura final: qualquer frase que soe como copy de marketing volta ao passo 2.

## Exemplo

**Antes (slop):**

> 🚀 No mundo acelerado do desenvolvimento moderno, o Docker emergiu como uma ferramenta revolucionária que está transformando a maneira como construímos software. Neste guia abrangente, vamos mergulhar profundamente no universo dos containers. Além disso, é importante notar que essa tecnologia não apenas melhora a produtividade, mas também garante escalabilidade robusta e impressionante.

**Depois (padrão do repositório):**

> O Docker é uma plataforma de software que permite criar, testar e implantar aplicações rapidamente. Ele utiliza a tecnologia de containers para empacotar uma aplicação e suas dependências em um ambiente isolado, garantindo que a aplicação funcione de forma consistente em diferentes ambientes.

## Regras

- **PT-BR, sempre.** O texto final deve ler como nota de estudo do autor, não como post de blog tech.
- **Corte antes de reescrever.** A maioria do slop morre com deleção; reescrita é o segundo recurso.
- **Dense, não decorativo.** Cada frase deve carregar fato, instrução ou caveat — se não carrega nenhum dos três, vai embora.
- **Ritmo variado.** Alterne frases curtas e longas; simetria perfeita denuncia máquina.
- **Nada de emojis.** O corpus não usa em nenhum arquivo.
- **Preserve a seção "Referências"** com os links originais; ela fecha os docs técnicos do autor.
- **Não invente confiança.** Se o slop original afirma algo sem fonte e você não pode verificar no código, remova ou sinalize.

## Checklist

- [ ] Leu o alvo inteiro e 2-3 arquivos irmãos do corpus antes de reescrever
- [ ] Primeira frase define o assunto, sem hook retórico ou contextualização genérica
- [ ] Removeu adjetivos de marketing, tríades e construções "não apenas… mas também"
- [ ] Removeu transições burocráticas ("É importante notar que", "Além disso," em série)
- [ ] Cortou ou fundiu conclusão que repetia o corpo
- [ ] Aplicou a ordem de seções do corpus (definição → conceitos → comandos → tabelas → dúvidas → referências)
- [ ] Comandos com intro imperativa e caveats em bullets depois do código
- [ ] Nenhum bloco de código, comando, path, URL ou diagrama foi alterado
- [ ] Links internos relativos e hierarquia de headings preservados
- [ ] Zero emojis; texto em PT-BR com termos técnicos em inglês onde o corpus usa
- [ ] Nenhum fato inventado; lacunas factuais sinalizadas ao usuário
