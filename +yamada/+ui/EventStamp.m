classdef EventStamp
    % EventStamp Bind a UI request to the document, component, and revision it was issued for.
    %   A UI surface captures a stamp when it issues a request, and the receiver
    %   acts on the stamp's own target only while the stamp is still current. The
    %   receiver therefore never infers the target from selection at delivery.
    %
    %   Example:
    %       stamp = yamada.ui.EventStamp(document, componentId, revision);
    %       if stamp.isCurrent(document, revision), remove(stamp.ComponentId); end

    properties (SetAccess = immutable)
        % Document - Document the request was issued for, or empty when the issuer has no document scope.
        Document yamada.model.DocumentModel = yamada.model.DocumentModel.empty

        % ComponentId - Component the request targets, or "" for a document-wide request.
        ComponentId string = ""

        % Revision - Issuer-defined revision that must still be current at delivery.
        Revision
    end

    methods
        function obj = EventStamp(document, componentId, revision)
            % EventStamp Capture the target and revision of one request.
            arguments (Input)
                document yamada.model.DocumentModel {mustBeScalarOrEmpty}
                componentId (1, 1) string
                revision
            end
            arguments (Output)
                obj (1, 1) yamada.ui.EventStamp
            end
            obj.Document = document;
            obj.ComponentId = componentId;
            obj.Revision = revision;
        end

        function tf = isCurrent(obj, document, revision)
            % isCurrent Accept the request only for its document, an existing target, and the current revision.
            %   A stamp without a document accepts any current document. An empty
            %   document skips the target check for issuers that hold no document.
            arguments (Input)
                obj (1, 1) yamada.ui.EventStamp
                document yamada.model.DocumentModel {mustBeScalarOrEmpty}
                revision
            end
            arguments (Output)
                tf (1, 1) logical
            end
            tf = yamada.model.RevisionToken.isSame(obj.Revision, revision);
            % The issuing document must still be the displayed one.
            if tf && ~isempty(obj.Document)
                tf = isscalar(document) && isvalid(obj.Document) && obj.Document == document;
            end
            % A component target must still exist in the receiving document.
            if tf && strlength(obj.ComponentId) > 0 && ~isempty(document)
                tf = ~isempty(document.getComponent(obj.ComponentId));
            end
        end
    end

    methods (Static)
        function stamp = fromOverlay(data, requireComponent)
            % fromOverlay Read a stamp from a Preview overlay request, or return empty when malformed.
            %   The overlay belongs to the displayed document, so its stamp has no document scope.
            arguments (Input)
                data
                requireComponent (1, 1) logical
            end
            arguments (Output)
                stamp yamada.ui.EventStamp {mustBeScalarOrEmpty}
            end
            stamp = yamada.ui.EventStamp.empty;
            % Overlay events carry a numeric revision and, for targeted requests, a component Id.
            if ~isstruct(data) || ~isscalar(data) || ~isfield(data, "revision") || ...
                    ~isnumeric(data.revision) || ~isscalar(data.revision)
                return
            end
            componentId = "";
            if requireComponent
                if ~isfield(data, "componentId"), return, end
                componentId = string(data.componentId);
                if ~isscalar(componentId) || strlength(componentId) == 0, return, end
            end
            stamp = yamada.ui.EventStamp(yamada.model.DocumentModel.empty, componentId, double(data.revision));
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
