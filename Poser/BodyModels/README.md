BodyFeatures.mlmodelc and BodyJoints.mlmodelc go here. They read poses in imported photos as well as the library's own model does, but are too big for git (about 510 MB). Without them the app builds and uses the smaller BodyPose.mlpackage.

Make them with `Tools/ReferenceLibrary/large_body_model.py`, then run this for each of the two packages it writes:

    xcrun coremlcompiler compile <name>.mlpackage Poser/BodyModels --platform ios --deployment-target 26.0
