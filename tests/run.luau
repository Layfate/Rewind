--!nonstrict
-- Runs the test suite: `lune run tests/run` or `luau tests/run.luau`.

local TestKit = require("./TestKit")

local failed = TestKit.run({
	{ name = "Basics", spec = require("./Basics.spec") },
	{ name = "Codec", spec = require("./Codec.spec") },
	{ name = "Timeline", spec = require("./Timeline.spec") },
	{ name = "Predictor", spec = require("./Predictor.spec") },
	{ name = "Authority", spec = require("./Authority.spec") },
	{ name = "EndToEnd", spec = require("./EndToEnd.spec") },
})

if failed > 0 then
	error(("%d test(s) failed"):format(failed), 0)
end
