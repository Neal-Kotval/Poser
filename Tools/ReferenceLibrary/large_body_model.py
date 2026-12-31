"""Converts Meta's SAM 3D Body to Core ML, so imported photos can get the same poses as the library.

Writes BodyFeatures.mlpackage (the image network, 840M weights) and BodyJoints.mlpackage (the pose decoder with the
body rig built in). Load BodyJoints with compute units set to CPU only: Apple's GPU compiler sometimes crashes on it
("mps.matmul op contracting dimensions differ"), and the CPU is about as fast. Needs the setup in bodies.py, plus coremltools and a clone of
https://github.com/Naturalpad-studio/InstantHMR for its convertible copy of the rig.

    python large_body_model.py --code sam-3d-body --dinov3 dinov3 --weights <folder> --mhr mhr_model.pt \\
        --instanthmr InstantHMR --output <folder>
"""
import argparse
import math
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

import bodies

# The joints of Body3D in order, then the ears.
JOINTS = bodies.JOINTS + bodies.EARS
WRISTS = bodies.JOINTS[4:6]
SIDE, CELLS = 512, 32


class Features(torch.nn.Module):
    """A 512 pixel crop, 0 to 255 -> what the image network sees in each of 32 x 32 cells."""

    def __init__(self, model):
        super().__init__()
        network = model.backbone.encoder.float()
        self.patches, self.blocks, self.norm = network.patch_embed.proj, network.blocks, network.norm
        self.register_buffer("extra", torch.cat([network.cls_token, network.storage_tokens], 1).detach())
        sine, cosine = network.rope_embed(H=CELLS, W=CELLS)
        self.register_buffer("sine", sine.detach().float())
        self.register_buffer("cosine", cosine.detach().float())
        self.register_buffer("mean", model.image_mean[None].clone())
        self.register_buffer("deviation", model.image_std[None].clone())
        for block in self.blocks:
            block.attn.qkv.bias.data *= block.attn.qkv.bias_mask

    def turn(self, x):
        first, second = x.chunk(2, -1)
        return x * self.cosine + torch.cat([-second, first], -1) * self.sine

    def attend(self, layer, x):
        _, count, width = x.shape
        skip, heads = self.extra.shape[1], layer.num_heads
        values = F.linear(x, layer.qkv.weight, layer.qkv.bias)
        query, key, value = [part.reshape(1, count, heads, width // heads).transpose(1, 2) for part in values.chunk(3, -1)]
        query, key = [torch.cat([part[:, :, :skip], self.turn(part[:, :, skip:])], 2) for part in (query, key)]
        x = F.scaled_dot_product_attention(query, key, value)
        return layer.proj(x.transpose(1, 2).reshape(1, count, width))

    def forward(self, image):
        x = self.patches((image / 255 - self.mean) / self.deviation).flatten(2).transpose(1, 2)
        x = torch.cat([self.extra, x], 1)
        for block in self.blocks:
            x = x + self.attend(block.attn, block.norm1(x)) * block.ls1.gamma
            x = x + block.mlp(block.norm2(x)) * block.ls2.gamma
        return self.norm(x[:, self.extra.shape[1]:]).transpose(1, 2).reshape(1, -1, CELLS, CELLS)


class Joints(torch.nn.Module):
    """Features, the person's cutout and the view -> where 14 joints are in the crop (-1 to 1), and in meters.

    `mask` is the cutout in the same crop, 0 to 1, and `masked` is 1 when there is one. `view` is the crop's center
    from the middle of the photo, and its side, all divided by the focal length. `wrists` is where the left and right
    wrist are known to be in the crop, 0 to 1, and a 1, or zeros.
    """

    def __init__(self, model, rig):
        super().__init__()
        prompts = model.prompt_encoder
        self.shrink_mask, self.layers, self.final = prompts.mask_downscaling, model.decoder.layers, model.decoder.norm_final
        self.ray_mix, self.ray_norm = model.ray_cond_emb.conv, model.ray_cond_emb.norm
        self.start, self.pose, self.camera = model.init_to_token_mhr, model.head_pose.proj, model.head_camera.proj
        self.place_flat, self.look = model.keypoint_posemb_linear, model.keypoint_feat_linear
        self.place_solid, self.rig = model.keypoint3d_posemb_linear, rig

        def keep(name, value):
            self.register_buffer(name, value.detach().float().clone())

        first_pose, first_camera = model.init_pose.weight, model.init_camera.weight
        keep("first_pose", first_pose)
        keep("first_camera", first_camera)
        self.hint = model.prompt_to_token
        keep("previous", model.prev_to_token_mhr(torch.cat([first_pose, first_camera], -1))[None])
        keep("no_hint", prompts.invalid_point_embed.weight)
        keep("wrist_names", torch.cat([prompts.point_embeddings[joint].weight for joint in WRISTS]))
        keep("hint_waves", prompts.pe_layer.positional_encoding_gaussian_matrix)
        points = torch.cat([model.hand_box_embedding.weight, model.keypoint_embedding.weight, model.keypoint3d_embedding.weight])
        keep("tokens", points[None])
        keep("grid", prompts.get_dense_pe((CELLS, CELLS)).flatten(2).transpose(1, 2))
        keep("no_mask", prompts.no_mask_embed.weight.reshape(1, -1, 1, 1))

        # Meta shrinks a picture of every pixel's direction. It's a straight ramp, so only the ramp needs shrinking.
        ramp = torch.arange(SIDE).float().expand(1, 1, SIDE, SIDE)
        ramp = F.interpolate(ramp, scale_factor=1 / 16, mode="bilinear", align_corners=False, antialias=True)[0, 0, 0] / SIDE - 0.5
        keep("across", ramp.repeat(CELLS))
        keep("down", ramp.repeat_interleave(CELLS))
        keep("waves", math.pi * torch.linspace(1, 32, 16))

        head = model.head_pose
        keep("size_mean", head.scale_mean[None])
        keep("size_parts", head.scale_comps)
        keep("hand_mean", head.hand_pose_mean[None])
        keep("hand_parts", head.hand_pose_comps)
        fingers = torch.cat([head.hand_joint_idxs_left, head.hand_joint_idxs_right])
        source = torch.arange(136)
        source[fingers] = 136 + torch.arange(len(fingers))
        self.register_buffer("source", source)
        body = torch.ones(1, 130)
        body[:, 62:116] = 0
        keep("not_hands", body)

        # Only the skin that the 70 points hang on has to be worked out.
        weights = head.keypoint_mapping[:70]
        skin, bones = weights[:, :-127], weights[:, -127:]
        used = (skin != 0).any(0).nonzero()[:, 0]
        keep("from_skin", skin[:, used])
        keep("from_bones", bones)
        keep("rest", rig.base_shape[used])
        keep("shapes", rig.shape_vectors[:, used].flatten(1))
        keep("skin_weight", rig.skin_weight[used])
        self.register_buffer("skin_joint", rig.skin_joint[used])
        self.register_buffer("picked", torch.tensor(JOINTS))

    def points(self, values):
        """The network's numbers for a body -> its 70 points in meters."""
        from mhr_body import _compose, _normalize, _rotate, _to_camera_axes
        from mhr_cont import cont_to_body_params, cont_to_hand_params, rot6d_to_rotmat, rotmat_to_euler_xyz
        turn, pose, shape, size, left, right, _ = values.split([6, 260, 45, 28, 54, 54, 72], -1)
        # Meta hands the rig these angles in the opposite order.
        angles = rotmat_to_euler_xyz(rot6d_to_rotmat(turn)).flip(-1)
        hands = [cont_to_hand_params(self.hand_mean + hand @ self.hand_parts) for hand in (left, right)]
        pose = cont_to_body_params(pose)[:, :130] * self.not_hands
        whole = torch.cat([torch.zeros_like(angles), angles, pose, *hands], -1).index_select(-1, self.source)
        skeleton = self.rig.skeleton(torch.cat([whole, self.size_mean + size @ self.size_parts], -1))
        count, bones = self.skin_joint.shape
        rest = self.rest + (shape @ self.shapes).reshape(1, count, 3)
        bone = _compose(skeleton, self.rig.inverse_bind_pose).index_select(1, self.skin_joint.flatten())
        bone = bone.reshape(1, count, bones, 8)
        moved = bone[..., :3] + _rotate(_normalize(bone[..., 3:7]), bone[..., 7:] * rest.unsqueeze(2))
        skin = (moved * self.skin_weight[..., None]).sum(2)
        return self.from_bones @ _to_camera_axes(skeleton[..., :3]) + self.from_skin @ _to_camera_axes(skin)

    def read(self, token, view):
        """The pose token -> 70 points in meters, where they are in the crop (-0.5 to 0.5), and the camera."""
        solid = self.points(self.pose(token) + self.first_pose)
        scale, across, down = (self.camera(token) + self.first_camera).split(1, -1)
        size = -scale * view[:, 2:]
        camera = torch.cat([across + 2 * view[:, :1] / size, 2 * view[:, 1:2] / size - down, 2 / size], -1)
        placed = solid + camera[:, None]
        flat = (placed[..., :2] / placed[..., 2:] - view[:, None, :2]) / view[:, None, 2:]
        return solid, flat, placed[..., 2:], camera

    def forward(self, features, mask, masked, view, wrists):
        features = features + masked * self.shrink_mask(mask) + (1 - masked) * self.no_mask
        rays = torch.stack([view[:, :1] + self.across * view[:, 2:], view[:, 1:2] + self.down * view[:, 2:],
                            torch.ones(1, CELLS * CELLS)], -1)
        waves = (rays[..., None] * self.waves).flatten(2)
        rays = torch.cat([rays, torch.sin(waves), torch.cos(waves)], -1).transpose(1, 2).reshape(1, 99, CELLS, CELLS)
        features = self.ray_norm(self.ray_mix(torch.cat([features, rays], 1)))
        cells = features.flatten(2).transpose(1, 2)

        spots = 2 * math.pi * ((2 * wrists[..., :2] - 1) @ self.hint_waves)
        hints = torch.cat([torch.sin(spots), torch.cos(spots)], -1) + self.wrist_names
        hints = self.hint(wrists[..., 2:] * hints + (1 - wrists[..., 2:]) * self.no_hint)
        start = self.start(torch.cat([view, self.first_pose, self.first_camera], -1))[None]
        tokens = torch.cat([start, self.previous, hints, self.tokens], 1)
        places = torch.cat([torch.zeros_like(start), self.previous, hints, torch.zeros_like(self.tokens[:, :2])], 1)
        flat_places = solid_places = torch.zeros(1, 70, tokens.shape[-1])
        for index, layer in enumerate(self.layers):
            tokens, _ = layer(tokens, cells, torch.cat([places, flat_places, solid_places], 1), self.grid)
            solid, flat, depth, camera = self.read(self.final(tokens[:, :1])[:, 0], view)
            if index == len(self.layers) - 1:
                break
            seen = ((flat.abs() <= 0.5).all(-1, keepdim=True) & (depth >= 1e-5)).float()
            flat_places = self.place_flat(flat) * seen
            solid_places = self.place_solid(solid - (solid[:, 9:10] + solid[:, 10:11]) / 2)
            found = F.grid_sample(features, flat[:, :, None] * 2, mode="bilinear", padding_mode="zeros", align_corners=False)
            found = self.look(found[..., 0].transpose(1, 2) * seen)
            tokens = torch.cat([tokens[:, :6], tokens[:, 6:76] + found, tokens[:, 76:]], 1)
        return flat.index_select(1, self.picked) * 2, solid.index_select(1, self.picked), camera


def convert(network, inputs, outputs, precision, weights):
    import coremltools as ct
    import coremltools.optimize.coreml as compress
    with torch.no_grad():
        traced = torch.jit.trace(network.eval(), tuple(torch.zeros(kind.shape.shape) + 0.5 for kind in inputs), check_trace=False)
    model = ct.convert(traced, inputs=inputs, outputs=[ct.TensorType(name=name) for name in outputs],
                       minimum_deployment_target=ct.target.iOS18, compute_precision=precision, skip_model_load=True)
    model = compress.linear_quantize_weights(model, compress.OptimizationConfig(
        compress.OpLinearQuantizerConfig(mode="linear_symmetric", **weights)))
    model.license = "SAM License, see BodyPose-LICENSE.txt"
    return model


def convert_features(network):
    import coremltools as ct
    image = ct.ImageType(name="image", shape=(1, 3, SIDE, SIDE), color_layout=ct.colorlayout.RGB)
    # Meta runs this part in half precision too. 4 bits with a scale per 32 weights moved 0.5% of joints by over 5%.
    return convert(network, [image], ["features"], ct.precision.FLOAT16,
                   dict(dtype="int4", granularity="per_block", block_size=32))


def convert_joints(network):
    import coremltools as ct
    shapes = dict(features=(1, 1280, CELLS, CELLS), mask=(1, 1, SIDE, SIDE), masked=(1, 1, 1, 1), view=(1, 3), wrists=(1, 2, 3))
    # The rig chains over a hundred rotations, which half precision is too coarse for.
    return convert(network, [ct.TensorType(name=name, shape=shape) for name, shape in shapes.items()],
                   ["joints2D", "joints3D", "camera"], ct.precision.FLOAT32, dict(dtype="int8", granularity="per_channel"))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("code", "dinov3", "weights", "mhr", "instanthmr", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    options = parser.parse_args()
    sys.path.insert(0, str(options.instanthmr / "training"))
    from mhr_body import MHRBody
    model = bodies.load(options).model.to("cpu").float()
    convert_joints(Joints(model, MHRBody.from_rig(options.mhr))).save(str(options.output / "BodyJoints.mlpackage"))
    convert_features(Features(model)).save(str(options.output / "BodyFeatures.mlpackage"))


if __name__ == "__main__":
    main()
