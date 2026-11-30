Libertinus Math 7.051

The ePub and print builds use static/OTF/LibertinusMath-Regular.otf from the upstream release.
HTML uses a WOFF2 copy of the OTF. The copy keeps the OpenType MATH table.
OFL.txt comes from the same release. It contains the SIL Open Font License 1.1.
https://github.com/alerque/libertinus/releases/tag/v7.051

To reproduce the WOFF2, use fontTools 4.67.0 with Brotli 1.2.1.
Run this command in the font folder:
python3 -m fontTools.ttLib.woff2 compress LibertinusMath-Regular.otf

SHA-256 of Libertinus-7.051.zip
4d9be29b5cb380c35af8ba967abcc752ad1e07be1f738a9789c33e0dd7478c92

SHA-256 of LibertinusMath-Regular.otf
ded714b0d3808af527438ed7a85f16933133f66a12104c4a83db4cc248888011

SHA-256 of LibertinusMath-Regular.woff2
144e8cd237b018592cfcd31ef22c536fe0cad3ad1e43c473ce59f298bd70ab21
