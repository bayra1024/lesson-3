#!/usr/bin/env python3
"""
Export pretrained torchvision MobileNetV2 to TorchScript.
Outputs: model_mobilenet_v2.ts.pt
"""
import torch
from torchvision.models import mobilenet_v2, MobileNet_V2_Weights


weights = MobileNet_V2_Weights.DEFAULT
model = mobilenet_v2(weights=weights)
model.eval()


example = torch.randn(1, 3, 224, 224)
traced = torch.jit.trace(model, example)
traced.save("model_mobilenet_v2.ts.pt")
print("Saved TorchScript model to model_mobilenet_v2.ts.pt")
