"""Converts InstantHMR medium-commercial to Poser/BodyPose.mlpackage, which reads poses in imported photos.

Only the medium-commercial weights may be used commercially. The other sizes were trained on research-only photos.

    git clone https://github.com/Naturalpad-studio/InstantHMR
    uv venv -p 3.11 && uv pip install 'numpy<2' torch==2.7.0 torchvision coremltools timm 'scipy<1.15' scikit-learn \\
        matplotlib tqdm roma pillow 'opencv-python-headless<4.12'

The checkpoint is pytorch/medium-commercial/instanthmr-medium-commercial.pth in the Hugging Face repo
momolesang/InstantHMR. mhr_model.pt comes in assets.zip at github.com/facebookresearch/MHR/releases.

    python body_model.py --code InstantHMR --checkpoint <file>.pth --mhr mhr_model.pt --output Poser/BodyPose.mlpackage
"""
import argparse
import sys
from pathlib import Path

import coremltools as ct
import coremltools.optimize.coreml as compress
import torch

# The joints of Body3D in order, then the ears.
JOINTS = [5, 6, 7, 8, 62, 41, 9, 10, 11, 12, 13, 14, 3, 4]


class BodyPose(torch.nn.Module):
    """A 288 pixel crop -> where 14 joints are in it (-1 to 1), and in meters with Z away from the camera."""

    def __init__(self, network, rig):
        super().__init__()
        self.network, self.rig = network, rig
        weights = rig.W_vert[JOINTS]
        used = (weights != 0).any(0).nonzero()[:, 0]
        skin = rig.landmark_vertices[used]
        self.register_buffer("from_skin", weights[:, used])
        self.register_buffer("from_joints", rig.W_joint[JOINTS])
        self.register_buffer("rest", rig.base_shape[skin])
        self.register_buffer("shapes", rig.shape_vectors[:, skin].flatten(1))
        self.register_buffer("skin_joint", rig.skin_joint[skin])
        self.register_buffer("skin_weight", rig.skin_weight[skin])
        self.register_buffer("picked", torch.tensor(JOINTS))
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("deviation", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))

    def forward(self, image, view):
        from mhr_body import _compose, _normalize, _rotate, _to_camera_axes
        out = self.network((image / 255 - self.mean) / self.deviation, view)
        skeleton = self.rig.skeleton(out["mhr_params"])
        points, bones = self.skin_joint.shape
        rest = self.rest + (out["shape_params"] @ self.shapes).reshape(1, points, 3)
        bone = _compose(skeleton, self.rig.inverse_bind_pose).index_select(1, self.skin_joint.flatten())
        bone = bone.reshape(1, points, bones, 8)
        moved = bone[..., :3] + _rotate(_normalize(bone[..., 3:7]), bone[..., 7:] * rest.unsqueeze(2))
        skin = (moved * self.skin_weight[..., None]).sum(2)
        solid = self.from_joints @ _to_camera_axes(skeleton[..., :3]) + self.from_skin @ _to_camera_axes(skin)
        return out["joints_2d"].index_select(1, self.picked), solid, out["cam_trans"]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("code", "checkpoint", "mhr", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    options = parser.parse_args()
    sys.path.insert(0, str(options.code / "training"))
    torch.backends.mha.set_fastpath_enabled(False)
    import train
    from mhr_body import MHRBody

    state = torch.load(options.checkpoint, map_location="cpu", weights_only=True)
    state = {name.replace("_orig_mod.", ""): value for name, value in state.get("model_state_dict", state).items()}
    config, _ = train.config_from_checkpoint(state, options.checkpoint)
    config.kp2d_bins = state["head_2d_logits.bias"].shape[0] // 2
    config.kp2d_range = float(state["kp2d_bin_centers"][-1])
    network = train.InstantHMRStudent(config, pretrained=False).eval()
    network.load_state_dict(state)
    rig = MHRBody.from_rig(options.mhr).eval()
    pose = BodyPose(network, rig).eval()

    image, view = torch.rand(1, 3, 288, 288) * 255, torch.tensor([[0.1, 0.05, 0.6]])
    with torch.no_grad():
        out = network((image / 255 - pose.mean) / pose.deviation, view)
        whole, _ = rig(out["mhr_params"], out["shape_params"])
        assert (whole[0, JOINTS] - pose(image, view)[1][0]).abs().max() < 1e-4, "the shortened rig disagrees with the full one"
        traced = torch.jit.trace(pose, (image, view), check_trace=False)

    # Attention overflows in half precision on the CPU and comes out as NaN.
    precise = ("scaled_dot_product_attention", "softmax", "matmul")
    model = ct.convert(
        traced, minimum_deployment_target=ct.target.iOS18,
        inputs=[ct.ImageType(name="image", shape=(1, 3, 288, 288), color_layout=ct.colorlayout.RGB),
                ct.TensorType(name="view", shape=(1, 3))],
        outputs=[ct.TensorType(name=name) for name in ("joints2D", "joints3D", "camera")],
        compute_precision=ct.transform.FP16ComputePrecision(op_selector=lambda op: op.op_type not in precise))
    eight_bits = compress.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel")
    model = compress.linear_quantize_weights(model, compress.OptimizationConfig(eight_bits))
    model.license = "SAM License, see BodyPose-LICENSE.txt"
    model.save(str(options.output))


if __name__ == "__main__":
    main()
