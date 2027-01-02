classdef SourceRuleMemo < handle
    % SourceRuleMemo Remember values the source rules derive from statement text alone.
    %   A source rule reads some values only from the text of one statement
    %   and the catalog, such as the factory, parent, and arguments of a
    %   creation statement. Each such value is a pure function of its key,
    %   so a value remembered under a key equals the value computed anew,
    %   whichever document, edit, or position the statement came from. A
    %   memo holds the values of one runtime registry and one source
    %   registry; shared returns a new memo when either changes. Values that
    %   carry a source position are never remembered.
    %
    %   Example:
    %       memo = yamada.source.SourceRuleMemo.shared(registry, sourceRegistry);
    %       value = memo.value("creation", text, @() computeFromText(text));

    properties (SetAccess = private)
        % Id - Identity of this memo, which names its pair of registries.
        Id string = ""
        % Registry - Runtime registry the remembered values were read with.
        Registry yamada.model.ComponentRegistry = yamada.model.ComponentRegistry.empty
        % SourceRegistry - Source registry the remembered values were read with.
        SourceRegistry yamada.model.ComponentRegistry = yamada.model.ComponentRegistry.empty
    end

    properties (Access = private)
        Values dictionary = dictionary(string([]), {})
    end

    properties (Constant, Access = private)
        % Limit - Number of values after which the memo starts again empty.
        Limit = 50000
    end

    methods (Static)
        function memo = shared(registry, sourceRegistry)
            % shared Return the memo of REGISTRY and SOURCEREGISTRY, empty when either differs from the last one.
            arguments (Input)
                registry (1, 1) yamada.model.ComponentRegistry
                sourceRegistry (1, 1) yamada.model.ComponentRegistry
            end
            arguments (Output)
                memo (1, 1) yamada.source.SourceRuleMemo
            end
            persistent current
            if isempty(current) || current.Registry ~= registry || current.SourceRegistry ~= sourceRegistry
                current = yamada.source.SourceRuleMemo(registry, sourceRegistry);
            end
            memo = current;
        end
    end

    methods
        function result = value(obj, kind, key, compute)
            % value Return the value of KIND for KEY, computing it once with COMPUTE.
            %   COMPUTE must read nothing but KEY and the memo's registries.
            arguments (Input)
                obj (1, 1) yamada.source.SourceRuleMemo
                kind (1, 1) string
                key (1, 1) string
                compute (1, 1) function_handle
            end
            arguments (Output)
                result
            end
            entry = kind + newline + key;
            if isKey(obj.Values, entry)
                result = obj.Values{entry};
                return
            end
            result = compute();
            if numEntries(obj.Values) >= yamada.source.SourceRuleMemo.Limit
                obj.Values = dictionary(string([]), {});
            end
            obj.Values{entry} = result;
        end
    end

    methods (Access = private)
        function obj = SourceRuleMemo(registry, sourceRegistry)
            % SourceRuleMemo Create an empty memo for one pair of registries.
            arguments (Input)
                registry (1, 1) yamada.model.ComponentRegistry
                sourceRegistry (1, 1) yamada.model.ComponentRegistry
            end
            arguments (Output)
                obj (1, 1) yamada.source.SourceRuleMemo
            end
            obj.Registry = registry;
            obj.SourceRegistry = sourceRegistry;
            obj.Id = string(java.util.UUID.randomUUID());
        end
    end
end

%{
Copyright (C) 2026-2027 Nobuto Kaitoh

This file is part of yamada.

yamada is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

yamada is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with yamada. If not, see <https://www.gnu.org/licenses/>.
%}
