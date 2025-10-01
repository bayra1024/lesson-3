#!/usr/bin/env python3
import argparse
import json
import os
from typing import List


from PIL import Image
import torch
import numpy as np


# Стандартні статистики ImageNet
IMAGENET_MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
IMAGENET_STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)


def load_labels(labels_path: str) -> List[str]:
    """Завантажити список класів ImageNet (1000 рядків)."""
    with open(labels_path, "r", encoding="utf-8") as f:
        labels = [line.strip() for line in f.readlines() if line.strip()]
    return labels


def preprocess(img_path: str) -> torch.Tensor:
    """Перетворення зображення у тензор (1,3,224,224)."""
    img = Image.open(img_path).convert("RGB")

    # Resize коротшої сторони до 256
    w, h = img.size
    if w < h:
        new_w, new_h = 256, int(h * 256 / w)
    else:
        new_h, new_w = 256, int(w * 256 / h)
        img = img.resize((new_w, new_h), Image.BILINEAR)

    # Center crop 224x224
    left = (img.width - 224) // 2
    top = (img.height - 224) // 2
    img = img.crop((left, top, left + 224, top + 224))

    # -> numpy (H,W,3) float32 [0..1]
    x = np.asarray(img, dtype=np.float32) / 255.0
    # нормалізація по каналах
    x = (x - IMAGENET_MEAN) / IMAGENET_STD
    # -> (1,3,224,224) Tensor
    x = np.transpose(x, (2, 0, 1))  # (3,224,224)
    x = torch.from_numpy(x).unsqueeze(0)
    return x


def main():
    parser = argparse.ArgumentParser(description="TorchScript inference (MobileNetV2)")
    parser.add_argument("image", help="Шлях до зображення")
    parser.add_argument(
        "--model",
        default=os.environ.get("MODEL_PATH", "model_mobilenet_v2.ts.pt"),
        help="Шлях до TorchScript .pt моделі",
    )
    parser.add_argument(
        "--labels",
        default=os.environ.get("LABELS_PATH", "imagenet_classes.txt"),
        help="Шлях до файлу з класами ImageNet",
    )
    parser.add_argument(
        "--topk", type=int, default=3, help="Скільки топ-класів показати"
    )
    args = parser.parse_args()

    # Завантаження моделі
    model = torch.jit.load(args.model, map_location="cpu")
    model.eval()

    # Препроцесинг
    x = preprocess(args.image)

    # Інференс
    with torch.inference_mode():
        logits = model(x)  # (1,1000)
        probs = torch.softmax(logits, dim=1)[0]
        topk = torch.topk(probs, k=args.topk)

    # Завантаження лейблів
    labels = load_labels(args.labels)

    # Формування результату
    results = [
        {
            "rank": i + 1,
            "label": (
                labels[idx.item()]
                if idx.item() < len(labels)
                else f"class_{idx.item()}"
            ),
            "index": idx.item(),
            "prob": float(prob.item()),
        }
        for i, (prob, idx) in enumerate(zip(topk.values, topk.indices))
    ]

    print(
        json.dumps({"image": args.image, "topk": results}, ensure_ascii=False, indent=2)
    )


if __name__ == "__main__":
    main()
