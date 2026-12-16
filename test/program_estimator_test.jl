@testitem "Program estimator" setup = [TestSetup] begin
    arithmetic = @csgrammar begin
        Real = 1 | 2
        Real = Real * Real
        Real = Real + Real
    end

    multityped = @csgrammar begin
        Real = 1 | 2
        Real = Real + Real
        Bool = true
        Bool = Real < Real
        Bool = Bool && Bool
        Real = Bool ? Real : Real
    end

    @testset "matches enumeration on a single grammar" begin
        g = @csgrammar begin
            Real = |(1:9)
        end

        @test count_programs(g, :Real, max_depth=1) == 9
        @test count_programs(g, :Real, max_depth=3) == 9
        @test count_programs(g, :Real, max_size=1) == 9
        @test count_programs(g, :Real, max_size=4) == 9
        @test count_programs_by_size(g, :Real, 3) == [9, 0, 0]
    end

    @testset "matches enumeration on a depth bound" begin
        for grammar ∈ [arithmetic, multityped], symbol ∈ nonterminals(grammar), depth ∈ 1:3
            @test count_programs(grammar, symbol; max_depth=depth) ==
                  length(BFSIterator(grammar, symbol, max_depth=depth, max_size=typemax(Int)))
        end
    end

    @testset "matches enumeration on a size bound" begin
        for grammar ∈ [arithmetic, multityped], symbol ∈ nonterminals(grammar), size ∈ 1:5
            @test count_programs(grammar, symbol; max_size=size) ==
                  length(BFSIterator(grammar, symbol, max_depth=typemax(Int), max_size=size))
        end
    end

    @testset "matches enumeration on a combined bound" begin
        for grammar ∈ [arithmetic, multityped], symbol ∈ nonterminals(grammar),
            depth ∈ 1:3, size ∈ 1:5

            @test count_programs(grammar, symbol; max_depth=depth, max_size=size) ==
                  length(BFSIterator(grammar, symbol, max_depth=depth, max_size=size))
        end
    end

    @testset "counts per size sum up to the total" begin
        by_size = count_programs_by_size(arithmetic, :Real, 7)
        @test by_size == [2, 0, 8, 0, 64, 0, 640]
        @test sum(by_size) == count_programs(arithmetic, :Real, max_size=7)
    end

    @testset "handles unproductive and empty cases" begin
        # Every derivation of `Bool` is infinite, so it holds no programs at all.
        unproductive = @csgrammar begin
            Real = 1
            Bool = Bool && Bool
        end
        @test count_programs(unproductive, :Bool, max_depth=100) == 0
        @test count_programs(unproductive, :Bool, max_size=100) == 0

        @test count_programs(arithmetic, :Real, max_depth=0) == 0
        @test count_programs(arithmetic, :Real, max_size=0) == 0
        @test isempty(count_programs_by_size(arithmetic, :Real, 0))
    end

    @testset "is fast on counts that cannot be enumerated" begin
        # 2^(2^20) programs at depth 21, so this must not enumerate anything.
        @test count_programs(arithmetic, :Real, max_depth=21) > big(2)^(2^20)
        @test count_programs(arithmetic, :Real, max_size=101) > big(10)^50
    end

    @testset "argument validation" begin
        @test_throws ArgumentError count_programs(arithmetic, :Real)
        @test_throws ArgumentError count_programs(arithmetic, :Bool, max_depth=2)
        @test_throws ArgumentError count_programs_by_size(arithmetic, :Bool, 2)
    end

    @testset "ignores constraints" begin
        constrained = @csgrammar begin
            Real = 1 | 2
            Real = Real * Real
        end
        addconstraint!(constrained, Forbidden(RuleNode(3, [RuleNode(1), RuleNode(1)])))

        @test count_programs(constrained, :Real, max_depth=2) == 6
        @test length(BFSIterator(constrained, :Real, max_depth=2)) == 5
    end

    @testset "ProgramCounts: the table holds what the functions count" begin
        for grammar ∈ [arithmetic, multityped]
            counts = ProgramCounts(grammar, 8)
            for symbol ∈ nonterminals(grammar)
                @test count_programs_by_size(counts, symbol) == count_programs_by_size(grammar, symbol, 8)
                # with depth layers (a depth bound below the size bound) and without
                @test count_programs_by_size(grammar, symbol, 8; max_depth=7)[1:7] == count_programs_by_size(counts, symbol)[1:7]
                @test count_programs(counts, symbol; max_size=5) == count_programs(grammar, symbol; max_size=5)
                @test count_programs(counts, symbol; max_size=0) == 0
                # split by the rule at the root
                by_root = sum(counts.by_childtypes[child_types(grammar, rule)][1:8] for rule ∈ grammar.bytype[symbol])
                @test by_root == counts.by_type[symbol]
            end
        end
        counts = ProgramCounts(arithmetic, 7; numtype=Int)
        @test count_programs(counts, :Real) isa Int
        @test count_programs(counts, :Real) == count_programs(arithmetic, :Real; max_size=7)
        @test isempty(count_programs_by_size(ProgramCounts(arithmetic, 0), :Real))
        @test_throws ArgumentError count_programs(counts, :Real; max_size=8)
        @test_throws ArgumentError count_programs(counts, :Bool)
        # the returned vector is a copy
        count_programs_by_size(counts, :Real)[1] = 100
        @test counts.by_type[:Real][1] == 2
    end

    @testset "completions of a partial program match enumeration" begin
        # multityped: 1 | 2, 3: Real + Real, 4: true, 5: Real < Real, 6: Bool && Bool, 7: Bool ? Real : Real
        max_size = 7
        counts = ProgramCounts(multityped, max_size)
        real, bool = Hole(get_domain(multityped, :Real)), Hole(get_domain(multityped, :Bool))
        uniform = UniformHole(BitVector([1, 1, 0, 0, 0, 0, 0]), [])
        partial_programs = [
            real,
            Hole(BitVector([1, 0, 1, 0, 0, 0, 0])),                     # a smaller domain
            Hole(falses(7)),                                            # nothing fits
            uniform,
            RuleNode(1),
            RuleNode(3, [RuleNode(1), RuleNode(2)]),                    # complete
            RuleNode(3, [real, RuleNode(2)]),
            RuleNode(3, [real, real]),
            RuleNode(7, [bool, uniform, real]),
            RuleNode(7, [RuleNode(5, [real, uniform]), RuleNode(1), Hole(BitVector([0, 1, 0, 0, 0, 0, 1]))]),
        ]
        programs = [freeze_state(p) for p ∈ BFSIterator(multityped, :Real; max_size)]
        for partial ∈ partial_programs
            sizes = [length(p) for p ∈ programs if is_subdomain(p, partial)]
            @test count_programs_by_size(counts, partial) == [count(==(s), sizes) for s ∈ 1:max_size]
            @test count_programs(counts, partial; max_size=5) == count(≤(5), sizes)
        end
        # more nodes than the counts cover
        @test count_programs(ProgramCounts(multityped, 2), RuleNode(3, [real, real])) == 0

        # the holes of a solver's tree
        tree = get_tree(UniformSolver(multityped, RuleNode(7, [RuleNode(4), uniform, UniformHole(BitVector([1, 1, 0, 0, 0, 0, 0]), [])])))
        @test count_programs(counts, tree) == 4
    end

    @testset "a grammar with a removed rule" begin
        grammar = deepcopy(multityped)
        remove_rule!(grammar, 1)
        @test count_programs(grammar, :Real; max_size=1) == 1
        @test count_programs_by_size(grammar, :Real, 6) == count_programs_by_size(ProgramCounts(grammar, 6), :Real)
        @test count_programs_by_size(grammar, :Real, 6)[1:5] == count_programs_by_size(grammar, :Real, 6; max_depth=5)[1:5]
    end
end
