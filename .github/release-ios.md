## Resona · Build 109

- Stream all 24 ACE-Step SFT transformer layers from the original package instead of loading the entire DiT network on devices with up to 9 GiB RAM and in CPU or CPU + Neural Engine mode. This trades speed for lower memory demand. The VAE keeps the selected Core ML preference.
- Follow actual solver and layer progress in Music Studio. The sampler checks for cancellation, critical temperature and low memory between projections.
- See Resona's physical footprint and percentage of device RAM above both editors. This is not total system usage or a prediction of the iOS memory limit.

Install the unsigned IPA with SideStore. Existing verified model files are reused. First-time generation requires the separate ACE-Step download. Physical iPhone stability, timing and audio quality require on-device verification.
