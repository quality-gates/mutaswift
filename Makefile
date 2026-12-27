MESSWIFT ?= ../messwift/.build/release/messwift
M = .build/release/mutaswift

.PHONY: verify
verify:
	swift test
	swift build -c release
	"$(MESSWIFT)" Sources text unusedcode,design,codesize
	python3 Scripts/integration.py
	$(M) --dry-run > .build/plan.json
	$(M) --coverage --min-msi 60 --min-covered-msi 80 --json > .build/self.json
	python3 Scripts/check.py .build/plan.json .build/self.json

.PHONY: uat
uat:
	swift build -c release
	python3 Scripts/acceptance.py
	python3 Scripts/integration.py
	python3 Scripts/differential.py
	python3 Benchmarks/gaps.py --execute
	python3 Benchmarks/areas.py --execute

.PHONY: uat-xcode
uat-xcode:
	swift build -c release
	python3 -B Scripts/xcode.py
