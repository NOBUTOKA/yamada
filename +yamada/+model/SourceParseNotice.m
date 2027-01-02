classdef SourceParseNotice < handle
    % SourceParseNotice Announce whole-source parses that a document runs for its own commands.
    %   A document and the candidates and shadow copies built from it share one
    %   notice, so an editor that follows its displayed document hears every
    %   parse that the document's commands run. The notice names no editor and
    %   holds no UI; a document without a follower parses silently.
    %
    %   Example:
    %       listener = addlistener(document.ParseNotice, "Started", @(~, ~) disp("parsing"));

    events
        % Started - A whole-source parse began for the document's command.
        Started
        % Finished - That parse ended, after success or an error.
        Finished
    end

    methods (Access = ?yamada.model.DocumentModel)
        function cleanup = announce(obj)
            % announce Notify Started now and Finished when the returned cleanup is released.
            arguments (Input)
                obj (1, 1) yamada.model.SourceParseNotice
            end
            arguments (Output)
                cleanup (1, 1) onCleanup
            end
            notify(obj, "Started");
            cleanup = onCleanup(@() obj.finish());
        end
    end

    methods (Access = private)
        function finish(obj)
            % finish Notify Finished unless the notice was already destroyed.
            arguments (Input)
                obj (1, 1) yamada.model.SourceParseNotice
            end
            if isvalid(obj), notify(obj, "Finished"); end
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
