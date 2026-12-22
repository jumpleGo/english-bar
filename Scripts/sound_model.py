# Перевод wav2vec2 (звуки espeak) в Core ML. Аргументы: <папка с config.json и pytorch_model.bin> <куда.mlpackage>
import sys

import coremltools as ct
import coremltools.optimize.coreml as cto
import torch
from transformers import Wav2Vec2Config, Wav2Vec2ForCTC

src, out = sys.argv[1], sys.argv[2]
cfg = Wav2Vec2Config.from_json_file(f"{src}/config.json")
cfg._attn_implementation = "eager"
model = Wav2Vec2ForCTC(cfg)
model.load_state_dict(torch.load(f"{src}/pytorch_model.bin", map_location="cpu", weights_only=True, mmap=True))
torch.nn.utils.parametrize.remove_parametrizations(model.wav2vec2.encoder.pos_conv_embed.conv, "weight")
model.eval()


class LogProbs(torch.nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m

    def forward(self, x):
        return torch.log_softmax(self.m(x).logits, -1)


with torch.no_grad():
    traced = torch.jit.trace(LogProbs(model), torch.randn(1, 64000), check_trace=False)
# Длины в секундах должны совпадать с SoundModel.lengths
shapes = ct.EnumeratedShapes([[1, 16000 * s] for s in (2, 3, 4, 6, 8, 12)], default=[1, 64000])
ml = ct.convert(traced, inputs=[ct.TensorType("audio", shape=shapes)], outputs=[ct.TensorType("logp")],
                minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16,
                compute_units=ct.ComputeUnit.CPU_AND_GPU)
quant = cto.OptimizationConfig(cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8"))
cto.linear_quantize_weights(ml, quant).save(out)
