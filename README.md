### TorchScript Inference (MobileNetV2)
#### Цей міні-проект показує, як експортувати попередньо навчений файл torchvision.models.mobilenet_v2 у TorchScript (.pt) та контейнеризувати командний рядок виведення двома способами:

 #### Товстий образ (база Ubuntu/Python, повний набір інструментів, >1 ГБ)

#### Тонкий образ (багатоетапний, мінімальний час виконання без apt на завершальному етапі)

#### Структура проєкту
```
.
├── inference.py                 # CLI: takes an image path, prints top‑3 classes
├── export_model.py              # Exports pretrained MobileNetV2 to TorchScript
├── requirements_fat.txt         # Fat image requirements
├── requirements_builder.txt     # Builder stage requirements for slim
├── requirements_runtime.txt     # Runtime stage requirements for slim
├── Dockerfile.fat               # Fat image
├── Dockerfile.slim              # Slim multi‑stage image
├── .dockerignore
└── README.md                    # How to build & run
```
#### Збірка образів

### Fat-образ (великий, >1GB)

```bash
docker build -t ml-fat -f Dockerfile.fat .

```
### Slim-образ (multi-stage, мінімальний)

```bash
docker build -t ml-slim -f Dockerfile.slim .
```

#### Приклад запуску:

#### Скачайте або покладіть зображення у папку examples/. Наприклад:
```bash
curl -L -o examples/cat.jpg https://images.unsplash.com/photo-1518791841217-8f162f1e1131
```
#### Запустіть контейнер:

### Fat-образ
```bash
docker run --rm -v /c/Users/CFC/Downloads/GitHub/lesson-3/examples:/data ml-fat  /data/cat.jpg --topk 3
```
### Slim-образ
```bash
docker run --rm -v /c/Users/CFC/Downloads/GitHub/lesson-3/examples:/data ml-slim /data/cat.jpg --topk 3
```

#### Отримаєте JSON з топ-3 класами ImageNet для вашого зображення.
```
{
  "image": "/data/cat.jpg",
  "topk": [
    {
      "rank": 1,
      "label": "tiger cat",
      "index": 282,
      "prob": 0.237081378698349
    },
    {
      "rank": 2,
      "label": "tabby",
      "index": 281,
      "prob": 0.18986806273460388
    },
    {
      "rank": 3,
      "label": "Egyptian cat",
      "index": 285,
      "prob": 0.037149976938962936
    }
  ]
}
```

#### Точні розміри  можна перевірити після збірки:
```bash
docker images | grep ml-

ml-slim      latest    a17efde2bfed   About a minute ago   1.38GB
ml-fat       latest    5db6f8ddad3f   4 minutes ago        2.81GB
```

#### Кількість і розмір кожного шару:
```bash
docker history ml-fat | wc -l
24
```
```bash
docker history ml-slim | wc -l
19
```


### Запуск (PowerShell; підстав свій шлях)
```bash
docker run --rm -v /c/Users/CFC/Downloads/GitHub/lesson-3/examples:/data ml-slim /data/cat.jpg --topk 3
docker run --rm -v /c/Users/CFC/Downloads/GitHub/lesson-3/examples:/data ml-fat  /data/cat.jpg --topk 3
```

#### Ось чому «жирний» образ — проблема:

* **Зайві пакети**: тягне CUDA/torchvision/компілятори/apt-toolchain, які не потрібні в рантаймі → більше CVE, важче оновлювати.
* **Великий розмір (GBи)**: довгі pull/push у CI/CD, повільні деплоя та cold-start, зростають витрати на реєстр і трафік.
* **Повільні білди та слабкий кеш**: будь-яка зміна ламає кеш шарів → хвилини очікування на кожен пайплайн.
* **Вища RAM/диск-футпринт**: більше місця в нодах/агентах, частіше OOM/eviction у Kubernetes.
* **Безпека**: ширша поверхня атаки (зайві bin/lib), більше критичних CVE, складніше підтримувати патчі.

#### Пропозиції з подальшої оптимізації:

1. Використовуй **CPU-only PyTorch** з `numpy<2` і мінімальними залежностями.
2. Зафіксуй версії пакетів і додавай `--no-cache-dir`, щоб уникнути зайвих шарів.
3. Оновлюй базовий образ (`python:3.10.15-slim` або `3.11-slim`) та ставь `apt-get upgrade`.
4. Запускай контейнер **non-root user** і додавай healthcheck/entrypoint-скрипт.
5. Для продакшна розглянь **квантизацію моделі** та FastAPI API замість CLI.
