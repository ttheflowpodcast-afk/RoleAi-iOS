## Resona · Build 108

- Music Studio streams Qwen3 layer by layer on the CPU in CPU and CPU + Neural Engine modes, using the same full ACE-Step SFT weights. Core ML keeps the selected preference for the sampler and VAE.
- Memory warnings now release cached intermediates without cancelling the music queue or deleting previews. The log reports completed Qwen layers and distinguishes user and system stops.
- Choose Music reference in Simple mode to import or preview an authorized track. Its first 30 seconds guide timbre through the native VAE and conditioning graph. Disconnecting the reference retains the local recording.

Install the unsigned IPA using SideStore. Existing verified model files are reused. First-time generation requires the separate ACE-Step download. Background execution remains subject to iOS limits. Device memory, latency and sound quality still need physical iPhone validation.
