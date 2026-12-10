.PHONY: test clean sw rvtests mutants
test:
	bash scripts/run_all.sh
sw:            # rebuild hazard tests + benchmark hex (needs riscv64-unknown-elf-gcc)
	bash scripts/build_sw.sh
rvtests:       # rebuild the riscv-tests rv32ui hex files (needs gcc + network)
	bash scripts/build_rvtests.sh
mutants:       # inject bugs into the pipeline and check the tests/assertions catch them
	bash scripts/mutation.sh
clean:
	rm -rf build
