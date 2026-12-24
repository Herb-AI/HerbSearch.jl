@testitem "Sampling grammar" setup = [TestSetup] begin

    @testset "Sampling with rand() returns programs in the given max_depth" begin
        arithmetic_grammar = @csgrammar begin
            X = X * X
            X = X + X
            X = X - X
            X = |(1:4)
        end
        
        # try for multiple depths
        for max_depth in 1:20
            expression_generated = rand(RuleNode, arithmetic_grammar, :X, max_depth)
            depth_generated = depth(expression_generated)
            
            @test depth(expression_generated) <= max_depth
        end
    end
    @testset "rand() gives the possible expressions for a certain max_depth" begin
        grammar = @csgrammar begin 
            A = B | C | F
            F = G
            C = D
            D = E
        end
        # A->B (depth 1) or A->F->G (depth 2) or A->C->D->E (depth 3)

        # For depth ≤ 1 the only option is A->B
        expression = rand(RuleNode, grammar, :A, 1)
        @test depth(expression) == 1
        @test expression == RuleNode(1)
        @test rulenode2expr(expression,grammar) in [:B,:C,:F]

        # For depth ≤ 2 the two options are A->B (depth 1) and A->B->G| A->C->G | A->F->G (depth 2)
        expression = rand(RuleNode, grammar, :A, 2)
        @test depth(expression) == 1 || depth(expression) == 2
        @test rulenode2expr(expression,grammar) in [:B,:C,:F,:G]
        
    end

    @testset "Sampling throws an error if all expressions have a higher depth than max_depth" begin
        grammar = @csgrammar begin 
            A = B 
            B = C
            C = D
            D = E
            E = F
        end
        # A->B->C->D->E->F (depth 5)
        real_depth = 5
        
        # it does not work for max_depth < 5
        for max_depth in 1:real_depth - 1
            @test_throws ErrorException expression = rand(RuleNode, grammar, :A, max_depth)
        end
        
        # it works for max_depth = 5
        expression = rand(RuleNode, grammar, :A, real_depth)
        @test depth(expression) == real_depth
    end

    @testset "Only one way to fill constraints" begin
        grammar = @csgrammar begin 
            Int = 1 
            Int = 2
            Int = 3
            Int = 4
            Int = Int + Int
        end
        for remaining_depth in 1:10

            skeleton = Hole(BitVector((true,true,true,true,true)))
            rulenode = RuleNode(
                5,[RuleNode(1), skeleton]
            )
            path_to_skeleton = get_path(rulenode,skeleton)
            constraint = Contains(3)

            addconstraint!(grammar, constraint)
            solver = GenericSolver(grammar, rulenode)

            answer = HerbSearch._rand_with_constraints!(skeleton, solver, path_to_skeleton, mindepth_map(grammar), remaining_depth)
            @test check_tree(constraint, answer)
            @test depth(answer) <= remaining_depth + length(path_to_skeleton)

        end
    end

    @testset "RandomSearchIterator undoes dead ends (#196)" begin
        @testset "No program satisfies the constraints" begin
            grammar = @csgrammar begin
                S = 1
                S = f(S)
            end
            addconstraint!(grammar, Contains(1))
            addconstraint!(grammar, Forbidden(RuleNode(1)))

            iter = HerbSearch.RandomSearchIterator(grammar, :S, max_depth=3)
            @test isnothing(iterate(iter))
        end

        @testset "The initial state is already infeasible" begin
            grammar = @csgrammar begin
                S = 1
            end
            addconstraint!(grammar, Forbidden(RuleNode(1)))

            iter = HerbSearch.RandomSearchIterator(grammar, :S, max_depth=3)
            @test isnothing(iterate(iter))
        end

        @testset "Dead ends are undone" begin
            # `h` makes the program larger than `max_size`, but that only shows after it has been chosen
            grammar = @csgrammar begin
                S = f(A, A)
                A = g(B)
                A = h(B, B)
                B = 2
                B = k(B)
            end
            only_program = RuleNode(1, [RuleNode(2, [RuleNode(4)]), RuleNode(2, [RuleNode(4)])])
            iter = HerbSearch.RandomSearchIterator(grammar, :S, max_size=5, max_depth=6)
            nr_programs = 0
            for program in Iterators.take(iter, 100)
                nr_programs += 1
                @test program == only_program
            end
            @test nr_programs == 100
        end

        @testset "The solver is restored if there is no program" begin
            # The constraints contradict each other, but the solver only notices that after some choices.
            # With `max_depth=5` there are too many combinations to try them all.
            grammar = @csgrammar begin
                X = 1 | 2 | x
                X = X + X
                X = X * X
            end
            addconstraint!(grammar, Contains(3))
            addconstraint!(grammar, Forbidden(RuleNode(3)))
            for max_depth in (2, 3, 5)
                iter = HerbSearch.RandomSearchIterator(grammar, :X, max_depth=max_depth)
                before = deepcopy(get_tree(iter.solver))
                @test isfeasible(iter.solver)
                @test isnothing(iterate(iter))
                @test isfeasible(iter.solver)
                @test get_tree(iter.solver) == before
                @test isempty(iter.path)
            end
        end

        @testset "Stochastic search does not run into dead ends" begin
            grammar = @csgrammar begin
                S = x
                S = -S
                S = abs(A)
                A = -B
                A = B + B
                B = 2
                B = 3
            end
            examples = [IOExample(Dict(:x => x), 1000x) for x in 1:3]
            for seed in 1:10
                Random.seed!(seed)
                iter = MHSearchIterator(grammar, :S, examples, mean_squared_error, max_depth=3)
                nr_programs = 0
                for program in Iterators.take(iter, 100)
                    nr_programs += 1
                    @test depth(program) <= 3
                end
                @test nr_programs == 100
            end
        end
    end

    @testset "Filling a hole below the root respects max_depth (#196)" begin
        grammar = @csgrammar begin
            S = x
            S = -S
            S = abs(A)
            A = -B
            A = B + B
            B = 2
            B = 3
        end
        # In `-hole`, `abs(A)` needs depth 4, so `x` and `-x` are the only ways to stay within depth 3
        for _ in 1:50
            solver = GenericSolver(grammar, RuleNode(2, [Hole(get_domain(grammar, :S))]), max_depth=3)
            iter = HerbSearch.RandomSearchIterator(solver, [1])
            program, _ = iterate(iter)
            @test program in [RuleNode(2, [RuleNode(1)]), RuleNode(2, [RuleNode(2, [RuleNode(1)])])]
        end
    end
end
