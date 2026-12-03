These byte-exact test fixtures came from Infomatictek/soulspirexi commit 69c0ada2c707e4439e77ab31667c04d3e6be2fbe, tests/fixtures/signed_release_contract_v1/.
The source commit omitted its disposable public verification key. The launcher tests compare the signed payload format and exercise signature verification with a local test key. They do not attest the supplied detached signatures.
