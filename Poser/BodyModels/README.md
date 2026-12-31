BodyFeatures.mlmodelc and BodyJoints.mlmodelc go here. They read poses in imported photos as well as the library's own model does, but are too big for git (about 510 MB). Without them the app builds and uses the smaller BodyPose.mlpackage.

BodyJoints needs its `wrists` input, added on December 30, 2026. With an older one the app still reads poses, but arms around someone stay wrong. App code from before that can't use the new one.

Make them with `Tools/ReferenceLibrary/large_body_model.py`, then run this for each of the two packages it writes:

    xcrun coremlcompiler compile <name>.mlpackage Poser/BodyModels --platform ios --deployment-target 26.0
